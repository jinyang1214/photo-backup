package repositories

import (
	"context"
	"database/sql"

	"backupserver/internal/db"
	"backupserver/internal/models"
)

// DeviceRepository 访问 devices 表。服务只存 token_hash / pair_code_hash，不存明文。
type DeviceRepository struct{}

// GetByTokenHash 用 token 的 SHA-256 查找设备。
func (r DeviceRepository) GetByTokenHash(ctx context.Context, q db.Querier, hash string) (*models.Device, error) {
	var d models.Device
	var last sql.NullString
	err := q.QueryRowContext(ctx, `
		SELECT id, pair_code_hash, name, token_hash, created_at, last_seen_at
		FROM devices WHERE token_hash = ?`, hash).Scan(
		&d.ID, &d.PairCodeHash, &d.Name, &d.TokenHash, &d.CreatedAt, &last)
	if err == sql.ErrNoRows {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	d.LastSeenAt = nullableString(last)
	return &d, nil
}

// Create 插入已配对设备。
func (r DeviceRepository) Create(ctx context.Context, q db.Querier, d *models.Device) error {
	_, err := q.ExecContext(ctx, `
		INSERT INTO devices(id, pair_code_hash, name, token_hash, created_at)
		VALUES(?, ?, ?, ?, ?)`,
		d.ID, d.PairCodeHash, d.Name, d.TokenHash, d.CreatedAt)
	return err
}

// Touch 更新最后活跃时间。
func (r DeviceRepository) Touch(ctx context.Context, q db.Querier, id, now string) error {
	_, err := q.ExecContext(ctx, "UPDATE devices SET last_seen_at=? WHERE id=?", now, id)
	return err
}
