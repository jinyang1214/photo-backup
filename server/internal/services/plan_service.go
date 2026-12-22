package services

import (
	"context"

	"backupserver/internal/apperror"
	"backupserver/internal/db"
	"backupserver/internal/models"
	"backupserver/internal/repositories"
	"backupserver/internal/storage"
)

// 备份计划结论动作（与客户端约定）。
const (
	PlanActionSkip   = "skip"
	PlanActionUpload = "upload"
)

// PlanService 提供「备份计划」对账：客户端只上报本地照片元数据（deterministic assetId、
// 本地指纹、所需必需资源类型），服务端以自身 assets / resources / blob 状态为准，逐张回答
// 「是否已完整备份」与「缺哪些必需资源类型」。
//
// 只读为主（仅给旧资产回填一次指纹），不创建资产、不改上传协议；
// 客户端拿到结论后只导出并上传缺失资源，已就绪资产零导出零哈希。
type PlanService struct {
	db        *db.DB
	assets    repositories.AssetRepository
	resources repositories.ResourceRepository
	blobs     *storage.BlobStore
}

// NewPlanService 构造计划服务。
func NewPlanService(database *db.DB, blobs *storage.BlobStore) *PlanService {
	return &PlanService{db: database, blobs: blobs}
}

// Plan 计算一批本地照片的对账结论。
// 恒有 Checked == Skipped + len(Uploads)，客户端可据此校验响应完整性。
// 整个批次放在一个 IMMEDIATE 事务里：指纹回填（首轮会写 2000+ 行）只提交一次，避免逐条 fsync。
func (s *PlanService) Plan(ctx context.Context, deviceID string, req *models.BackupPlanRequest) (*models.BackupPlanResponse, *apperror.AppError) {
	resp := &models.BackupPlanResponse{
		Checked: len(req.Items),
		Uploads: make([]models.BackupPlanUpload, 0),
	}
	var appErr *apperror.AppError

	txErr := s.db.WithImmediate(ctx, func(q db.Querier) error {
		for _, item := range req.Items {
			missing, action, err := s.planOne(ctx, q, deviceID, item)
			if err != nil {
				appErr = err
				return nil
			}
			if action == PlanActionUpload {
				resp.Uploads = append(resp.Uploads, models.BackupPlanUpload{
					AssetID:      item.AssetID,
					MissingTypes: missing,
				})
				continue
			}
			resp.Skipped++
		}
		return nil
	})
	if txErr != nil {
		return nil, apperror.Internal(txErr)
	}
	if appErr != nil {
		return nil, appErr
	}
	return resp, nil
}

// planOne 对单张本地照片做结论：upload（附缺失必需类型）或 skip。
func (s *PlanService) planOne(ctx context.Context, q db.Querier, deviceID string, item models.BackupPlanItem) ([]string, string, *apperror.AppError) {
	types := requiredPlanTypes(item)
	uploadAll := func() ([]string, string, *apperror.AppError) {
		return types, PlanActionUpload, nil
	}

	asset, err := s.assets.GetByID(ctx, q, item.AssetID)
	if err != nil {
		return nil, "", apperror.Internal(err)
	}
	// 服务端没有这张（首次备份 / 服务端被清空重建）或归属不符：按需要上传处理
	// （归属不符会在登记阶段被 403 拒绝，不在计划阶段静默 skip）。
	if asset == nil || asset.DeviceID != deviceID {
		return uploadAll()
	}

	// 指纹变化（照片被编辑/替换后的重传）：所有必需资源都需重传。
	if item.Fingerprint != "" && asset.Fingerprint != nil && *asset.Fingerprint != "" &&
		*asset.Fingerprint != item.Fingerprint {
		return uploadAll()
	}
	// 旧资产没有指纹（指纹功能上线前已备份）：回填一次当前客户端指纹，后续才能察觉编辑。
	if item.Fingerprint != "" && (asset.Fingerprint == nil || *asset.Fingerprint == "") {
		if err := s.assets.UpdateFingerprint(ctx, q, asset.ID, item.Fingerprint); err != nil {
			return nil, "", apperror.Internal(err)
		}
	}

	if asset.Status == models.AssetDeleted {
		return uploadAll()
	}

	missing := make([]string, 0, len(types))
	for _, typ := range types {
		res, err := s.resources.GetByAssetAndType(ctx, q, asset.ID, typ)
		if err != nil {
			return nil, "", apperror.Internal(err)
		}
		if res == nil || res.Status != models.ResourceReady || res.StoragePath == nil ||
			!s.blobs.Exists(res.SHA256) {
			missing = append(missing, typ)
		}
	}
	if len(missing) == 0 {
		return nil, PlanActionSkip, nil
	}
	return missing, PlanActionUpload, nil
}

// requiredPlanTypes 取客户端声明的必需资源类型；未声明时按 isLive 兜底（photo / photo+pairedVideo）。
func requiredPlanTypes(item models.BackupPlanItem) []string {
	if len(item.Types) > 0 {
		return item.Types
	}
	if item.IsLive {
		return []string{models.TypePhoto, models.TypePairedVideo}
	}
	return []string{models.TypePhoto}
}
