package services

import (
	"context"

	"backupserver/internal/apperror"
	"backupserver/internal/db"
	"backupserver/internal/models"
	"backupserver/internal/repositories"
	"backupserver/internal/utils"
)

// ManifestService 提供还原校验清单与统计报告（F3 / AC-08 数据源）。
type ManifestService struct {
	db        *db.DB
	assets    repositories.AssetRepository
	resources repositories.ResourceRepository
	stats     repositories.StatsRepository
}

// NewManifestService 构造清单服务。
func NewManifestService(database *db.DB) *ManifestService {
	return &ManifestService{db: database}
}

// Manifest 按游标导出资产与其资源摘要，单次查询组装资源避免 N+1。
func (s *ManifestService) Manifest(ctx context.Context, deviceID, since string, limit int) (*models.ManifestData, *apperror.AppError) {
	normalized, err := utils.NormalizeISO(since)
	if err != nil {
		return nil, apperror.BadRequest("invalid since cursor: %s", since)
	}
	assets, next, err := s.assets.List(ctx, s.db, deviceID, normalized, limit)
	if err != nil {
		return nil, apperror.Internal(err)
	}
	resMap, err := s.resources.ListForManifest(ctx, s.db, deviceID, normalized)
	if err != nil {
		return nil, apperror.Internal(err)
	}

	items := make([]models.ManifestItem, 0, len(assets))
	for _, a := range assets {
		res := resMap[a.ID]
		if res == nil {
			res = make([]models.ManifestResource, 0)
		}
		items = append(items, models.ManifestItem{
			AssetID:           a.ID,
			Status:            a.Status,
			IsLive:            a.IsLive,
			ContentIdentifier: a.ContentIdentifier,
			CreationDate:      a.CreationDate,
			ExifJSON:          a.ExifJSON,
			SHA256:            a.SHA256,
			Resources:         res,
		})
	}
	return &models.ManifestData{NextCursor: next, Items: items}, nil
}

// Stats 汇总统计；failedCount 只计必需资源 failed 的资产（AC-10）。
func (s *ManifestService) Stats(ctx context.Context, deviceID string) (*models.StatsData, *apperror.AppError) {
	counts, err := s.stats.Counts(ctx, s.db, deviceID)
	if err != nil {
		return nil, apperror.Internal(err)
	}
	failedItems, err := s.stats.FailedItems(ctx, s.db, deviceID)
	if err != nil {
		return nil, apperror.Internal(err)
	}
	if failedItems == nil {
		failedItems = make([]models.FailedItem, 0)
	}
	seen := make(map[string]bool, len(failedItems))
	for _, item := range failedItems {
		seen[item.AssetID] = true
	}
	return &models.StatsData{
		AssetCount:     counts.AssetCount,
		LivePhotoCount: counts.LiveCount,
		ReadyCount:     counts.ReadyCount,
		PartialCount:   counts.PartialCount,
		FailedCount:    int64(len(seen)),
		SizeBytes:      counts.ReadySizeBytes,
		FailedItems:    failedItems,
	}, nil
}
