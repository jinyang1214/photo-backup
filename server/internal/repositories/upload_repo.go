package repositories

import (
	"context"
	"database/sql"

	"backupserver/internal/db"
	"backupserver/internal/models"
)

// UploadRepository 访问 upload_sessions 表；offset 以本表为服务端权威值。
type UploadRepository struct{}

// GetByTusID 按 tus 会话尾段查询。
func (r UploadRepository) GetByTusID(ctx context.Context, q db.Querier, tusID string) (*models.UploadSession, error) {
	return r.scanOne(ctx, q, "SELECT id, resource_id, tus_id, offset, expires_at FROM upload_sessions WHERE tus_id=?", tusID)
}

// GetByResourceID 按资源查询活跃会话。
func (r UploadRepository) GetByResourceID(ctx context.Context, q db.Querier, resourceID string) (*models.UploadSession, error) {
	return r.scanOne(ctx, q, "SELECT id, resource_id, tus_id, offset, expires_at FROM upload_sessions WHERE resource_id=? LIMIT 1", resourceID)
}

func (r UploadRepository) scanOne(ctx context.Context, q db.Querier, query string, arg string) (*models.UploadSession, error) {
	var s models.UploadSession
	err := q.QueryRowContext(ctx, query, arg).Scan(&s.ID, &s.ResourceID, &s.TusID, &s.Offset, &s.ExpiresAt)
	if err == sql.ErrNoRows {
		return nil, nil
	}
	return &s, err
}

// Insert 创建 tus 会话。
func (r UploadRepository) Insert(ctx context.Context, q db.Querier, s *models.UploadSession) error {
	_, err := q.ExecContext(ctx, `
		INSERT INTO upload_sessions(id, resource_id, tus_id, offset, expires_at)
		VALUES(?,?,?,?,?)`, s.ID, s.ResourceID, s.TusID, s.Offset, s.ExpiresAt)
	return err
}

// Advance 在 PATCH 成功后推进 offset（调用方已校验客户端 offset 精确匹配）。
func (r UploadRepository) Advance(ctx context.Context, q db.Querier, tusID string, offset int64) error {
	_, err := q.ExecContext(ctx, "UPDATE upload_sessions SET offset=? WHERE tus_id=?", offset, tusID)
	return err
}

// Delete 删除单个会话。
func (r UploadRepository) Delete(ctx context.Context, q db.Querier, tusID string) error {
	_, err := q.ExecContext(ctx, "DELETE FROM upload_sessions WHERE tus_id=?", tusID)
	return err
}

// DeleteByResource 资源上传完成后清理会话。
func (r UploadRepository) DeleteByResource(ctx context.Context, q db.Querier, resourceID string) error {
	_, err := q.ExecContext(ctx, "DELETE FROM upload_sessions WHERE resource_id=?", resourceID)
	return err
}

// DeleteExpired 清理过期会话，返回被清理的 tus_id 列表以便删除 staging 文件。
func (r UploadRepository) DeleteExpired(ctx context.Context, q db.Querier, now string) ([]string, error) {
	rows, err := q.QueryContext(ctx, "SELECT tus_id FROM upload_sessions WHERE expires_at < ?", now)
	if err != nil {
		return nil, err
	}
	ids := make([]string, 0)
	for rows.Next() {
		var id string
		if err = rows.Scan(&id); err != nil {
			rows.Close()
			return nil, err
		}
		ids = append(ids, id)
	}
	if err = rows.Err(); err != nil {
		rows.Close()
		return nil, err
	}
	rows.Close()
	if len(ids) == 0 {
		return ids, nil
	}
	for _, id := range ids {
		if _, err = q.ExecContext(ctx, "DELETE FROM upload_sessions WHERE tus_id=?", id); err != nil {
			return nil, err
		}
	}
	return ids, nil
}
