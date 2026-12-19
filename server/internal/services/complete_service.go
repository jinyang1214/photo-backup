package services

import (
	"context"
	"errors"

	"backupserver/internal/apperror"
	"backupserver/internal/db"
	"backupserver/internal/domain"
	"backupserver/internal/models"
	"backupserver/internal/repositories"
	"backupserver/internal/storage"
	"backupserver/internal/utils"
)

// CompleteService 负责上传完成校验与原子汇总态更新。
type CompleteService struct {
	db        *db.DB
	assets    repositories.AssetRepository
	resources repositories.ResourceRepository
	uploads   repositories.UploadRepository
	blobs     *storage.BlobStore
}

// NewCompleteService 构造完成服务。
func NewCompleteService(database *db.DB, blobs *storage.BlobStore) *CompleteService {
	return &CompleteService{db: database, blobs: blobs}
}

// Complete 在单个 BEGIN IMMEDIATE 事务内完成：校验 → 资源 ready → 重算汇总态 → 清理会话。
// 禁止先标 ready 再异步算汇总态；任何必需资源未齐时绝不标 ready。
func (s *CompleteService) Complete(ctx context.Context, deviceID, resourceID string, req *models.CompleteRequest) (*models.Asset, *apperror.AppError) {
	if !utils.IsSHA256Hex(req.Checksum) {
		return nil, apperror.BadRequest("checksum must be 64 lowercase hex characters")
	}

	now := utils.NowISO()
	var (
		result *models.Asset
		appErr *apperror.AppError
	)

	txErr := s.db.WithImmediate(ctx, func(q db.Querier) error {
		res, err := s.resources.GetByID(ctx, q, resourceID)
		if err != nil {
			return err
		}
		if res == nil {
			appErr = apperror.NotFound("resource %s not found", resourceID)
			return nil
		}
		asset, err := s.assets.GetByID(ctx, q, res.AssetID)
		if err != nil {
			return err
		}
		if asset == nil {
			appErr = apperror.NotFound("asset %s not found", res.AssetID)
			return nil
		}
		if asset.DeviceID != deviceID {
			appErr = apperror.Forbidden("resource %s does not belong to this device", resourceID)
			return nil
		}

		// 幂等：已 ready 且 checksum 相同直接返回当前资产，不重复改名 blob。
		if res.Status == models.ResourceReady && res.SHA256 == req.Checksum {
			result = asset
			return nil
		}

		// size / checksum 与登记值不符：只把资源标 failed，可选资源失败不冒泡。
		// 同时重算汇总态，确保任何必需资源 failed 时资产绝不残留 ready。
		if verifyErr := domain.VerifyUpload(res.Size, res.SHA256, req.UploadedSize, req.Checksum); verifyErr != nil {
			if err = s.resources.MarkFailed(ctx, q, resourceID); err != nil {
				return err
			}
			if _, err = s.assets.RecomputeAndUpdate(ctx, q, res.AssetID, now); err != nil {
				return err
			}
			appErr = apperror.ValidationFailed(
				"checksum or size mismatch: expected size=%d sha256=%s, got size=%d sha256=%s",
				res.Size, res.SHA256, req.UploadedSize, req.Checksum)
			return nil
		}

		session, err := s.uploads.GetByResourceID(ctx, q, resourceID)
		if err != nil {
			return err
		}
		if session == nil {
			appErr = apperror.Conflict("no active upload session for resource %s", resourceID)
			return nil
		}
		if session.Offset != req.UploadedSize {
			appErr = apperror.Conflict(
				"upload incomplete: server offset=%d, uploadedSize=%d", session.Offset, req.UploadedSize)
			return nil
		}

		// 服务端对已落盘原始字节再算一次 SHA-256，零丢失的最后一道闸门。
		relPath, err := s.blobs.Promote(session.TusID, res.SHA256)
		if err != nil {
			if errors.Is(err, storage.ErrChecksumMismatch) {
				if markErr := s.resources.MarkFailed(ctx, q, resourceID); markErr != nil {
					return markErr
				}
				if _, markErr := s.assets.RecomputeAndUpdate(ctx, q, res.AssetID, now); markErr != nil {
					return markErr
				}
				appErr = apperror.ValidationFailed(
					"server-side checksum mismatch for resource %s, expected %s", resourceID, res.SHA256)
				return nil
			}
			return err
		}

		if err = s.resources.MarkReady(ctx, q, resourceID, res.Size, relPath); err != nil {
			return err
		}
		// 步骤 3/4/5 同事务：汇总态与资源 ready 对外原子可见。
		result, err = s.assets.RecomputeAndUpdate(ctx, q, res.AssetID, now)
		if err != nil {
			return err
		}
		if err = s.uploads.DeleteByResource(ctx, q, resourceID); err != nil {
			return err
		}
		return nil
	})
	if txErr != nil {
		return nil, apperror.Internal(txErr)
	}
	if appErr != nil {
		return nil, appErr
	}
	return result, nil
}
