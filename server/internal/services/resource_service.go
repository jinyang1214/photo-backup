package services

import (
	"context"
	"net/http"
	"time"

	"backupserver/internal/apperror"
	"backupserver/internal/db"
	"backupserver/internal/models"
	"backupserver/internal/repositories"
	"backupserver/internal/storage"
	"backupserver/internal/utils"
)

const uploadSessionTTL = 24 * time.Hour

// ResourceService 处理资源登记与 tus 会话派发。
type ResourceService struct {
	db        *db.DB
	assets    repositories.AssetRepository
	resources repositories.ResourceRepository
	uploads   repositories.UploadRepository
	blobs     *storage.BlobStore
}

// NewResourceService 构造资源服务。
func NewResourceService(database *db.DB, blobs *storage.BlobStore) *ResourceService {
	return &ResourceService{db: database, blobs: blobs}
}

// Register 登记资源。返回 (结果, HTTP 状态, 错误)。
// 资产不存在时在单事务内隐式创建；幂等键 (assetId, type) 与 (device_id, local_identifier)。
func (s *ResourceService) Register(ctx context.Context, deviceID, assetID string, req *models.RegisterRequest) (*models.RegisterResult, int, *apperror.AppError) {
	if !utils.IsSHA256Hex(req.SHA256) {
		return nil, 0, apperror.BadRequest("sha256 must be 64 lowercase hex characters")
	}
	if req.Size <= 0 {
		return nil, 0, apperror.BadRequest("size must be positive")
	}

	// 保守默认：登记 .photo 但未显式声明是否 Live Photo 时，按 Live Photo 处理，
	// 缺 pairedVideo 就停在 partial（SPEC §12 步骤4 / AC-11，禁止冒充静态图成功）。
	// 静态照片必须显式传 isLive:false 才能在单 .photo ready 后转 ready。
	isLive := req.Type == models.TypePhoto || req.Type == models.TypePairedVideo || req.Type == models.TypeFullSizePairedVideo
	if req.IsLive != nil {
		isLive = *req.IsLive
	}
	localID := req.LocalIdentifier
	if localID == "" {
		localID = assetID
	}
	now := utils.NowISO()

	var (
		result *models.RegisterResult
		status int
		appErr *apperror.AppError
	)

	// 任何成功登记都必须重算汇总态：若先按静态图标 ready、随后补登记
	// pairedVideo 且 is_live 抬为 true，资产必须立刻回落到 partial。
	finish := func(q db.Querier) error {
		_, err := s.assets.RecomputeAndUpdate(ctx, q, assetID, now)
		return err
	}

	txErr := s.db.WithImmediate(ctx, func(q db.Querier) error {
		asset, err := s.assets.GetByID(ctx, q, assetID)
		if err != nil {
			return err
		}
		if asset != nil && asset.DeviceID != deviceID {
			appErr = apperror.Forbidden("asset %s does not belong to this device", assetID)
			return nil
		}
		byLocal, err := s.assets.GetByDeviceAndLocalID(ctx, q, deviceID, localID)
		if err != nil {
			return err
		}
		if byLocal != nil && byLocal.ID != assetID {
			appErr = apperror.Conflict("localIdentifier %s already maps to another asset", localID)
			return nil
		}

		if asset == nil {
			asset = &models.Asset{
				ID:                assetID,
				DeviceID:          deviceID,
				LocalIdentifier:   localID,
				Status:            models.AssetPending,
				IsLive:            isLive,
				CreationDate:      nonEmptyPtr(req.CreationDate),
				Location:          nonEmptyPtr(req.Location),
				ExifJSON:          nonEmptyPtr(req.ExifJSON),
				ContentIdentifier: nonEmptyPtr(req.ContentIdentifier),
				UpdatedAt:         now,
				Fingerprint:       nonEmptyPtr(req.Fingerprint),
			}
			if err = s.assets.Insert(ctx, q, asset); err != nil {
				return err
			}
		} else {
			// technical-research.md §9.3：同一资产两资源的配对编号必须一致，
			// 不一致时拒绝登记，禁止静默生成"图 + 无关视频"。
			if req.ContentIdentifier != "" && asset.ContentIdentifier != nil &&
				*asset.ContentIdentifier != req.ContentIdentifier {
				appErr = apperror.Conflict(
					"contentIdentifier mismatch for asset %s: registered=%s, got=%s",
					assetID, *asset.ContentIdentifier, req.ContentIdentifier)
				return nil
			}
			metaChanged := req.CreationDate != "" || req.Location != "" || req.ExifJSON != "" || req.ContentIdentifier != ""
			if req.Fingerprint != "" && (asset.Fingerprint == nil || *asset.Fingerprint != req.Fingerprint) {
				asset.Fingerprint = nonEmptyPtr(req.Fingerprint)
				metaChanged = true
			}
			if req.IsLive != nil {
				// 显式声明优先，允许 true→false 纠偏。
				asset.IsLive = *req.IsLive
				if err = s.assets.UpdateIsLive(ctx, q, assetID, asset.IsLive, now); err != nil {
					return err
				}
			} else if isLive && !asset.IsLive {
				asset.IsLive = true
				if err = s.assets.UpdateMeta(ctx, q, asset, now); err != nil {
					return err
				}
			}
			if metaChanged {
				asset.CreationDate = nonEmptyPtr(req.CreationDate)
				asset.Location = nonEmptyPtr(req.Location)
				asset.ExifJSON = nonEmptyPtr(req.ExifJSON)
				asset.ContentIdentifier = nonEmptyPtr(req.ContentIdentifier)
				if err = s.assets.UpdateMeta(ctx, q, asset, now); err != nil {
					return err
				}
			}
		}

		existing, err := s.resources.GetByAssetAndType(ctx, q, assetID, req.Type)
		if err != nil {
			return err
		}
		if existing != nil {
			// 内容变更（照片被编辑后重传）：同一 (asset, type) 的字节变了 → 覆盖为新内容。
			// 或已 ready 但 blob 文件丢失（自愈）：回到 pending 重新上传同一内容。
			contentChanged := existing.SHA256 != req.SHA256 || existing.Size != req.Size
			blobMissing := existing.Status == models.ResourceReady && !s.blobs.Exists(existing.SHA256)
			if contentChanged {
				if err = s.resources.ResetForNewContent(ctx, q, existing.ID, req.Size, req.SHA256); err != nil {
					return err
				}
				existing.Size = req.Size
				existing.SHA256 = req.SHA256
				existing.Status = models.ResourcePending
				existing.Offset = 0
				existing.StoragePath = nil
			} else if blobMissing {
				if err = s.resources.ResetForReupload(ctx, q, existing.ID); err != nil {
					return err
				}
				existing.Status = models.ResourcePending
				existing.Offset = 0
				existing.StoragePath = nil
			}
			uploadURL := s.existingUploadURL(ctx, q, existing.ID)
			// 尚未 ready 且旧会话已过期/被清理：补建新会话，让客户端可从头续传并 complete。
			if existing.Status != models.ResourceReady && uploadURL == nil {
				tusID := utils.NewID("u")
				session := &models.UploadSession{
					ID:         utils.NewID("s"),
					ResourceID: existing.ID,
					TusID:      tusID,
					Offset:     0,
					ExpiresAt:  utils.FormatISO(time.Now().Add(uploadSessionTTL)),
				}
				if err = s.uploads.Insert(ctx, q, session); err != nil {
					return err
				}
				url := "/api/v1/uploads/" + tusID
				uploadURL = &url
			}
			result = &models.RegisterResult{Resource: existing, Dedup: !contentChanged, UploadURL: uploadURL}
			status = http.StatusOK
			if err = finish(q); err != nil {
				return err
			}
			return nil
		}

		res := &models.Resource{
			ID:         utils.NewID("r"),
			AssetID:    assetID,
			Type:       req.Type,
			Size:       req.Size,
			SHA256:     req.SHA256,
			Status:     models.ResourcePending,
			Offset:     0,
			IsRequired: models.IsRequiredType(req.Type),
		}

		// 秒传：已有同内容 ready blob 直接复用，资源即刻 ready 并重算汇总态。
		reuse, err := s.resources.FindReadyBySHA(ctx, q, req.SHA256)
		if err != nil {
			return err
		}
		if reuse != nil && reuse.StoragePath != nil && s.blobs.Exists(req.SHA256) {
			res.Status = models.ResourceReady
			res.Offset = req.Size
			res.StoragePath = reuse.StoragePath
			if err = s.resources.Insert(ctx, q, res); err != nil {
				return err
			}
			result = &models.RegisterResult{Resource: res, Dedup: true, UploadURL: nil}
			status = http.StatusOK
			if err = finish(q); err != nil {
				return err
			}
			return nil
		}

		if err = s.resources.Insert(ctx, q, res); err != nil {
			return err
		}
		tusID := utils.NewID("u")
		session := &models.UploadSession{
			ID:         utils.NewID("s"),
			ResourceID: res.ID,
			TusID:      tusID,
			Offset:     0,
			ExpiresAt:  utils.FormatISO(time.Now().Add(uploadSessionTTL)),
		}
		if err = s.uploads.Insert(ctx, q, session); err != nil {
			return err
		}
		url := "/api/v1/uploads/" + tusID
		result = &models.RegisterResult{Resource: res, Dedup: false, UploadURL: &url}
		status = http.StatusCreated
		if err = finish(q); err != nil {
			return err
		}
		return nil
	})
	if txErr != nil {
		return nil, 0, apperror.Internal(txErr)
	}
	if appErr != nil {
		return nil, 0, appErr
	}
	return result, status, nil
}

// existingUploadURL 幂等命中时把仍存活的 tus 会话地址回给客户端。
func (s *ResourceService) existingUploadURL(ctx context.Context, q db.Querier, resourceID string) *string {
	session, err := s.uploads.GetByResourceID(ctx, q, resourceID)
	if err != nil || session == nil {
		return nil
	}
	url := "/api/v1/uploads/" + session.TusID
	return &url
}

func nonEmptyPtr(s string) *string {
	if s == "" {
		return nil
	}
	v := s
	return &v
}
