package repositories

import (
	"context"
	"database/sql"

	"backupserver/internal/db"
	"backupserver/internal/domain"
	"backupserver/internal/models"
)

// assetColumns 读取资产列；调用方查询必须写 "FROM assets a LEFT JOIN devices d ON d.id=a.device_id"，
// 以便同时带出上传者设备名 ownerName。
const assetColumns = `a.id, a.device_id, a.local_identifier, a.status, a.is_live,
	a.creation_date, a.location, a.exif_json, a.content_identifier, a.sha256, a.updated_at, a.fingerprint,
	COALESCE(d.name, '')`

type scanner interface{ Scan(dest ...any) error }

func scanAsset(row scanner) (*models.Asset, error) {
	var a models.Asset
	var isLive int64
	var creation, location, exif, cid, sha, fp sql.NullString
	if err := row.Scan(&a.ID, &a.DeviceID, &a.LocalIdentifier, &a.Status, &isLive,
		&creation, &location, &exif, &cid, &sha, &a.UpdatedAt, &fp, &a.OwnerName); err != nil {
		return nil, err
	}
	a.IsLive = intToBool(isLive)
	a.CreationDate = nullableString(creation)
	a.Location = nullableString(location)
	a.ExifJSON = nullableString(exif)
	a.ContentIdentifier = nullableString(cid)
	a.SHA256 = nullableString(sha)
	a.Fingerprint = nullableString(fp)
	return &a, nil
}

// AssetRepository 访问 assets 表。
type AssetRepository struct{}

// GetByID 按主键取资产（带上传者设备名）。
func (r AssetRepository) GetByID(ctx context.Context, q db.Querier, id string) (*models.Asset, error) {
	row := q.QueryRowContext(ctx, "SELECT "+assetColumns+
		" FROM assets a LEFT JOIN devices d ON d.id=a.device_id WHERE a.id=?", id)
	a, err := scanAsset(row)
	if err == sql.ErrNoRows {
		return nil, nil
	}
	return a, err
}

// GetByDeviceAndLocalID 按幂等键 (device_id, local_identifier) 取资产。
func (r AssetRepository) GetByDeviceAndLocalID(ctx context.Context, q db.Querier, deviceID, localID string) (*models.Asset, error) {
	row := q.QueryRowContext(ctx, "SELECT "+assetColumns+
		" FROM assets a LEFT JOIN devices d ON d.id=a.device_id WHERE a.device_id=? AND a.local_identifier=?",
		deviceID, localID)
	a, err := scanAsset(row)
	if err == sql.ErrNoRows {
		return nil, nil
	}
	return a, err
}

// Insert 隐式创建资产（资产创建折叠进资源登记，见 technical-research.md §7.2）。
func (r AssetRepository) Insert(ctx context.Context, q db.Querier, a *models.Asset) error {
	_, err := q.ExecContext(ctx, `
		INSERT INTO assets(id, device_id, local_identifier, status, creation_date,
		                   location, exif_json, content_identifier, is_live, updated_at, fingerprint)
		VALUES(?,?,?,?,?,?,?,?,?,?,?)`,
		a.ID, a.DeviceID, a.LocalIdentifier, models.AssetPending,
		nullOrString(a.CreationDate), nullOrString(a.Location), nullOrString(a.ExifJSON),
		nullOrString(a.ContentIdentifier), boolToInt(a.IsLive), a.UpdatedAt,
		nullOrString(a.Fingerprint))
	return err
}

// UpdateMeta 在已有资产上补充可选元数据（仅非空字段覆盖）。
func (r AssetRepository) UpdateMeta(ctx context.Context, q db.Querier, a *models.Asset, now string) error {
	_, err := q.ExecContext(ctx, `
		UPDATE assets SET
		  is_live = CASE WHEN ? = 1 THEN 1 ELSE is_live END,
		  creation_date = COALESCE(?, creation_date),
		  location = COALESCE(?, location),
		  exif_json = COALESCE(?, exif_json),
		  content_identifier = COALESCE(?, content_identifier),
		  fingerprint = COALESCE(?, fingerprint),
		  updated_at = ?
		WHERE id=?`,
		boolToInt(a.IsLive), nullOrString(a.CreationDate), nullOrString(a.Location),
		nullOrString(a.ExifJSON), nullOrString(a.ContentIdentifier),
		nullOrString(a.Fingerprint), now, a.ID)
	return err
}

// UpdateFingerprint 回填/更新资产本地指纹（供对齐与编辑检测）。不改 updated_at，
// 避免影响客户端按 updated_at 游标做的增量列表。
func (r AssetRepository) UpdateFingerprint(ctx context.Context, q db.Querier, id, fingerprint string) error {
	_, err := q.ExecContext(ctx, "UPDATE assets SET fingerprint=? WHERE id=?", fingerprint, id)
	return err
}

// UpdateIsLive 显式设置 is_live（允许 true→false，用于静态照片纠偏）。
func (r AssetRepository) UpdateIsLive(ctx context.Context, q db.Querier, id string, isLive bool, now string) error {
	_, err := q.ExecContext(ctx,
		"UPDATE assets SET is_live=?, updated_at=? WHERE id=?",
		boolToInt(isLive), now, id)
	return err
}

// RecomputeAndUpdate 在同一事务调用方内按必需资源重算汇总态并写回，返回新资产。
// Live Photo 的必需集合固定为 photo + pairedVideo，缺任一行都不能 ready。
func (r AssetRepository) RecomputeAndUpdate(ctx context.Context, q db.Querier, assetID, now string) (*models.Asset, error) {
	a, err := r.GetByID(ctx, q, assetID)
	if err != nil || a == nil {
		return nil, err
	}

	snapshots, err := r.requiredResourceState(ctx, q, a)
	if err != nil {
		return nil, err
	}
	status, sha := domain.RecomputeAssetStatus(snapshots)
	var assetSHA *string
	if sha != "" {
		assetSHA = &sha
	}

	if _, err = q.ExecContext(ctx,
		"UPDATE assets SET status=?, sha256=?, updated_at=? WHERE id=?",
		status, nullOrString(assetSHA), now, assetID); err != nil {
		return nil, err
	}
	return r.GetByID(ctx, q, assetID)
}

// requiredResourceState 返回必需资源快照。
// Live Photo 的必需集合固定为 photo + pairedVideo；缺失的那一类用 pending 占位，
// 保证 required_total=2，从而永远不会被判为 ready（零丢失红线）。
func (r AssetRepository) requiredResourceState(ctx context.Context, q db.Querier, a *models.Asset) ([]domain.ResourceSnapshot, error) {
	snapshots := make([]domain.ResourceSnapshot, 0, 2)

	if a.IsLive {
		for _, typ := range []string{models.TypePhoto, models.TypePairedVideo} {
			var sha sql.NullString
			var status string
			err := q.QueryRowContext(ctx,
				"SELECT sha256, status FROM resources WHERE asset_id=? AND type=?",
				a.ID, typ).Scan(&sha, &status)
			if err == sql.ErrNoRows {
				// 缺失的必需资源必须以 IsRequired=true 的 pending 快照占位，
				// 否则 RecomputeAssetStatus 会跳过它，导致只传静态图时被误判 ready。
				snapshots = append(snapshots, domain.ResourceSnapshot{
					Status: models.ResourcePending, IsRequired: true,
				})
				continue
			}
			if err != nil {
				return nil, err
			}
			snapshots = append(snapshots, domain.ResourceSnapshot{
				Status: status, SHA256: sha.String, IsRequired: true,
			})
		}
		return snapshots, nil
	}

	rows, err := q.QueryContext(ctx,
		"SELECT sha256, status FROM resources WHERE asset_id=? AND is_required=1", a.ID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var sha sql.NullString
		var status string
		if err = rows.Scan(&sha, &status); err != nil {
			return nil, err
		}
		snapshots = append(snapshots, domain.ResourceSnapshot{
			Status: status, SHA256: sha.String, IsRequired: true,
		})
	}
	return snapshots, rows.Err()
}

// Delete 物理删除资产及其上传会话、资源行（先子表后主表，保持引用完整）。
// 仅删除数据库记录；内容寻址的 blob 可能被其他资源按 sha256 共用，不做物理清理。
func (r AssetRepository) Delete(ctx context.Context, q db.Querier, assetID string) error {
	if _, err := q.ExecContext(ctx,
		"DELETE FROM upload_sessions WHERE resource_id IN (SELECT id FROM resources WHERE asset_id=?)",
		assetID); err != nil {
		return err
	}
	if _, err := q.ExecContext(ctx, "DELETE FROM resources WHERE asset_id=?", assetID); err != nil {
		return err
	}
	_, err := q.ExecContext(ctx, "DELETE FROM assets WHERE id=?", assetID)
	return err
}

// List 按 updated_at 游标增量拉取，返回下一页游标（空串表示已拉完）。
// deviceID 为空串时表示家庭共享库：返回同一服务端上全部设备的资产（每项带 ownerName）。
func (r AssetRepository) List(ctx context.Context, q db.Querier, deviceID, since string, limit int) ([]models.Asset, string, error) {
	query := "SELECT " + assetColumns + " FROM assets a LEFT JOIN devices d ON d.id=a.device_id WHERE a.updated_at > ?"
	args := []any{since, limit}
	if deviceID != "" {
		query = "SELECT " + assetColumns + " FROM assets a LEFT JOIN devices d ON d.id=a.device_id WHERE a.device_id=? AND a.updated_at > ?"
		args = []any{deviceID, since, limit}
	}
	query += " ORDER BY a.updated_at ASC LIMIT ?"
	rows, err := q.QueryContext(ctx, query, args...)
	if err != nil {
		return nil, "", err
	}
	defer rows.Close()
	items := make([]models.Asset, 0, limit)
	for rows.Next() {
		a, scanErr := scanAsset(rows)
		if scanErr != nil {
			return nil, "", scanErr
		}
		items = append(items, *a)
	}
	if err = rows.Err(); err != nil {
		return nil, "", err
	}
	next := ""
	if len(items) == limit {
		next = items[len(items)-1].UpdatedAt
	}
	return items, next, nil
}

// nullOrString 把可选字符串转为可入库参数。
func nullOrString(s *string) any {
	if s == nil {
		return nil
	}
	return *s
}
