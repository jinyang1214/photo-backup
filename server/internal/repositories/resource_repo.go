package repositories

import (
	"context"
	"database/sql"

	"backupserver/internal/db"
	"backupserver/internal/models"
)

const resourceColumns = `id, asset_id, type, size, sha256, status, offset, storage_path, is_required`

func scanResource(row scanner) (*models.Resource, error) {
	var r models.Resource
	var required int64
	var path sql.NullString
	if err := row.Scan(&r.ID, &r.AssetID, &r.Type, &r.Size, &r.SHA256,
		&r.Status, &r.Offset, &path, &required); err != nil {
		return nil, err
	}
	r.StoragePath = nullableString(path)
	r.IsRequired = intToBool(required)
	return &r, nil
}

// ResourceRepository 访问 resources 表。
type ResourceRepository struct{}

// GetByID 按主键取资源。
func (r ResourceRepository) GetByID(ctx context.Context, q db.Querier, id string) (*models.Resource, error) {
	row := q.QueryRowContext(ctx, "SELECT "+resourceColumns+" FROM resources WHERE id=?", id)
	res, err := scanResource(row)
	if err == sql.ErrNoRows {
		return nil, nil
	}
	return res, err
}

// GetByAssetAndType 登记幂等查询键 (asset_id, type)。
func (r ResourceRepository) GetByAssetAndType(ctx context.Context, q db.Querier, assetID, typ string) (*models.Resource, error) {
	row := q.QueryRowContext(ctx,
		"SELECT "+resourceColumns+" FROM resources WHERE asset_id=? AND type=?", assetID, typ)
	res, err := scanResource(row)
	if err == sql.ErrNoRows {
		return nil, nil
	}
	return res, err
}

// ListByAsset 返回资产下全部资源行（七态详情数据源）。
func (r ResourceRepository) ListByAsset(ctx context.Context, q db.Querier, assetID string) ([]models.Resource, error) {
	rows, err := q.QueryContext(ctx,
		"SELECT "+resourceColumns+" FROM resources WHERE asset_id=? ORDER BY type", assetID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := make([]models.Resource, 0)
	for rows.Next() {
		res, scanErr := scanResource(rows)
		if scanErr != nil {
			return nil, scanErr
		}
		items = append(items, *res)
	}
	return items, rows.Err()
}

// Insert 插入资源行。
func (r ResourceRepository) Insert(ctx context.Context, q db.Querier, res *models.Resource) error {
	_, err := q.ExecContext(ctx, `
		INSERT INTO resources(id, asset_id, type, size, sha256, status, offset, storage_path, is_required)
		VALUES(?,?,?,?,?,?,?,?,?)`,
		res.ID, res.AssetID, res.Type, res.Size, res.SHA256, res.Status,
		res.Offset, nullOrString(res.StoragePath), boolToInt(res.IsRequired))
	return err
}

// FindReadyBySHA 查找已落盘的同内容资源，用于秒传去重。
func (r ResourceRepository) FindReadyBySHA(ctx context.Context, q db.Querier, sha string) (*models.Resource, error) {
	row := q.QueryRowContext(ctx,
		"SELECT "+resourceColumns+" FROM resources WHERE sha256=? AND status='ready' AND storage_path IS NOT NULL LIMIT 1", sha)
	res, err := scanResource(row)
	if err == sql.ErrNoRows {
		return nil, nil
	}
	return res, err
}

// MarkUploading 在 tus PATCH 成功后推进 offset。
func (r ResourceRepository) MarkUploading(ctx context.Context, q db.Querier, id string, offset int64) error {
	_, err := q.ExecContext(ctx,
		"UPDATE resources SET status='uploading', offset=? WHERE id=?", offset, id)
	return err
}

// ResetForNewContent 覆盖同一 (asset_id, type) 资源为新内容（照片被编辑后重传）：作废旧上传会话、
// 重置进度与旧存储路径，由调用方再建新会话。旧 blob 留在内容寻址目录不作物理删除。
func (r ResourceRepository) ResetForNewContent(ctx context.Context, q db.Querier, id string, size int64, sha string) error {
	if _, err := q.ExecContext(ctx, "DELETE FROM upload_sessions WHERE resource_id=?", id); err != nil {
		return err
	}
	_, err := q.ExecContext(ctx,
		"UPDATE resources SET size=?, sha256=?, status='pending', offset=0, storage_path=NULL WHERE id=?",
		size, sha, id)
	return err
}

// ResetForReupload 使已 ready 但 blob 丢失的资源回到 pending（同内容重传，自愈）。
func (r ResourceRepository) ResetForReupload(ctx context.Context, q db.Querier, id string) error {
	if _, err := q.ExecContext(ctx, "DELETE FROM upload_sessions WHERE resource_id=?", id); err != nil {
		return err
	}
	_, err := q.ExecContext(ctx,
		"UPDATE resources SET status='pending', offset=0, storage_path=NULL WHERE id=?", id)
	return err
}

// MarkReady 在 complete 事务内把资源标记为 ready 并写入 blob 相对路径。
// 注意：database.md §5 的 resources DDL 无 updated_at 列，故此处不写时间戳
// （§4.2 伪代码中的 updated_at=:now 与可建表 DDL 冲突，以 DDL 为准）。
func (r ResourceRepository) MarkReady(ctx context.Context, q db.Querier, id string, size int64, path string) error {
	_, err := q.ExecContext(ctx,
		"UPDATE resources SET status='ready', offset=?, storage_path=? WHERE id=?",
		size, path, id)
	return err
}

// MarkFailed 校验失败只影响资源行；错误态冒泡由 service 按 is_required 决定。
func (r ResourceRepository) MarkFailed(ctx context.Context, q db.Querier, id string) error {
	_, err := q.ExecContext(ctx,
		"UPDATE resources SET status='failed' WHERE id=?", id)
	return err
}

// ListForManifest 一次性取该设备所有资产的 resource 摘要，避免清单导出 N+1。
func (r ResourceRepository) ListForManifest(ctx context.Context, q db.Querier, deviceID, since string) (map[string][]models.ManifestResource, error) {
	rows, err := q.QueryContext(ctx, `
		SELECT r.asset_id, r.type, r.size, r.sha256, r.status
		FROM resources r JOIN assets a ON a.id=r.asset_id
		WHERE a.device_id=? AND a.updated_at > ?
		ORDER BY r.asset_id, r.type`, deviceID, since)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	result := make(map[string][]models.ManifestResource)
	for rows.Next() {
		var assetID string
		var item models.ManifestResource
		if err = rows.Scan(&assetID, &item.Type, &item.Size, &item.SHA256, &item.Status); err != nil {
			return nil, err
		}
		result[assetID] = append(result[assetID], item)
	}
	return result, rows.Err()
}
