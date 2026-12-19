package repositories

import (
	"context"
	"database/sql"

	"backupserver/internal/db"
	"backupserver/internal/models"
)

// StatsRepository 为 /stats 提供聚合查询，避免逐资产 N+1。
type StatsRepository struct{}

// Counts 是资产维度的聚合计数。
type Counts struct {
	AssetCount     int64
	LiveCount      int64
	ReadyCount     int64
	PartialCount   int64
	ReadySizeBytes int64
}

// Counts 统计当前设备资产数与已 ready 资源字节数。
func (r StatsRepository) Counts(ctx context.Context, q db.Querier, deviceID string) (Counts, error) {
	var c Counts
	var live, ready, partial, size sql.NullInt64
	err := q.QueryRowContext(ctx, `
		SELECT COUNT(*),
		       SUM(CASE WHEN is_live=1 THEN 1 ELSE 0 END),
		       SUM(CASE WHEN status='ready' THEN 1 ELSE 0 END),
		       SUM(CASE WHEN status='partial' THEN 1 ELSE 0 END)
		FROM assets WHERE device_id=?`, deviceID).Scan(
		&c.AssetCount, &live, &ready, &partial)
	if err != nil {
		return c, err
	}
	err = q.QueryRowContext(ctx, `
		SELECT COALESCE(SUM(r.size),0)
		FROM resources r JOIN assets a ON a.id=r.asset_id
		WHERE a.device_id=? AND r.status='ready'`, deviceID).Scan(&size)
	if err != nil {
		return c, err
	}
	c.LiveCount = live.Int64
	c.ReadyCount = ready.Int64
	c.PartialCount = partial.Int64
	c.ReadySizeBytes = size.Int64
	return c, nil
}

// FailedItems 列出必需资源 failed 的资产（AC-10：可选资源失败不列入）。
func (r StatsRepository) FailedItems(ctx context.Context, q db.Querier, deviceID string) ([]models.FailedItem, error) {
	rows, err := q.QueryContext(ctx, `
		SELECT a.id, r.type
		FROM assets a JOIN resources r ON r.asset_id=a.id
		WHERE a.device_id=? AND r.is_required=1 AND r.status='failed'
		ORDER BY a.id, r.type`, deviceID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := make([]models.FailedItem, 0)
	for rows.Next() {
		var item models.FailedItem
		if err = rows.Scan(&item.AssetID, &item.ResourceType); err != nil {
			return nil, err
		}
		item.Reason = "required_resource_failed"
		items = append(items, item)
	}
	return items, rows.Err()
}
