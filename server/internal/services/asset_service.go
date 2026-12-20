package services

import (
	"context"

	"backupserver/internal/apperror"
	"backupserver/internal/db"
	"backupserver/internal/models"
	"backupserver/internal/repositories"
	"backupserver/internal/utils"
)

// AssetService 提供资产详情与增量清单，服务端只产出四态汇总。
type AssetService struct {
	db        *db.DB
	assets    repositories.AssetRepository
	resources repositories.ResourceRepository
}

// NewAssetService 构造资产服务。
func NewAssetService(database *db.DB) *AssetService {
	return &AssetService{db: database}
}

// Get 取资产详情并做设备归属校验（403 防止跨设备越权）。
func (s *AssetService) Get(ctx context.Context, deviceID, assetID string) (*models.Asset, *apperror.AppError) {
	a, err := s.assets.GetByID(ctx, s.db, assetID)
	if err != nil {
		return nil, apperror.Internal(err)
	}
	if a == nil {
		return nil, apperror.NotFound("asset %s not found", assetID)
	}
	if a.DeviceID != deviceID {
		return nil, apperror.Forbidden("asset %s does not belong to this device", assetID)
	}
	return a, nil
}

// Delete 从云空间删除资产：先做归属校验（404/403），再在同一事务内清理上传会话、资源与资产行。
func (s *AssetService) Delete(ctx context.Context, deviceID, assetID string) *apperror.AppError {
	a, appErr := s.Get(ctx, deviceID, assetID)
	if appErr != nil {
		return appErr
	}
	err := s.db.WithImmediate(ctx, func(q db.Querier) error {
		return s.assets.Delete(ctx, q, a.ID)
	})
	if err != nil {
		return apperror.Internal(err)
	}
	return nil
}

// List 按 since 游标增量拉取资产，nextCursor 为空串表示已拉完。
func (s *AssetService) List(ctx context.Context, deviceID, since string, limit int) (*models.AssetListData, *apperror.AppError) {
	normalized, err := utils.NormalizeISO(since)
	if err != nil {
		return nil, apperror.BadRequest("invalid since cursor: %s", since)
	}
	items, next, err := s.assets.List(ctx, s.db, deviceID, normalized, limit)
	if err != nil {
		return nil, apperror.Internal(err)
	}
	return &models.AssetListData{Assets: items, NextCursor: next}, nil
}

// ListResources 返回资产下全部资源行，供客户端派生七态详情。
func (s *AssetService) ListResources(ctx context.Context, deviceID, assetID string) (*models.ResourceListData, *apperror.AppError) {
	a, appErr := s.Get(ctx, deviceID, assetID)
	if appErr != nil {
		return nil, appErr
	}
	items, err := s.resources.ListByAsset(ctx, s.db, a.ID)
	if err != nil {
		return nil, apperror.Internal(err)
	}
	return &models.ResourceListData{Resources: items}, nil
}
