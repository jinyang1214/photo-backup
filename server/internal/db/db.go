// Package db 负责 SQLite 连接、迁移与 BEGIN IMMEDIATE 事务封装。
// 驱动 modernc.org/sqlite 为纯 Go 实现，不需要 CGO。
package db

import (
	"context"
	"database/sql"
	_ "embed"
	"fmt"
	"os"
	"path/filepath"

	_ "modernc.org/sqlite"
)

//go:embed schema/001_init.sql
var schemaSQL string

//go:embed schema/002_fingerprint.sql
var schemaV2SQL string

// Querier 是 *sql.DB / *sql.Conn / *sql.Tx 的共同接口。
// repository 全部接受 Querier，从而同时支持普通查询与事务内查询。
type Querier interface {
	ExecContext(ctx context.Context, query string, args ...any) (sql.Result, error)
	QueryContext(ctx context.Context, query string, args ...any) (*sql.Rows, error)
	QueryRowContext(ctx context.Context, query string, args ...any) *sql.Row
}

// DB 是带事务能力的数据库句柄。
type DB struct {
	*sql.DB
}

// Open 打开数据库、设置 PRAGMA 并执行首次迁移。
// DSN 中的 _pragma 会作用到连接池中的每一条连接（WAL/busy_timeout/foreign_keys）。
func Open(path string) (*DB, error) {
	// 首次部署时 data 目录可能不存在，SQLite 不会自动创建父目录。
	if dir := filepath.Dir(path); dir != "." && dir != "" {
		if err := os.MkdirAll(dir, 0o755); err != nil {
			return nil, fmt.Errorf("create db directory: %w", err)
		}
	}
	dsn := "file:" + path + "?_pragma=busy_timeout(5000)&_pragma=foreign_keys(1)&_pragma=journal_mode(WAL)"
	raw, err := sql.Open("sqlite", dsn)
	if err != nil {
		return nil, fmt.Errorf("open sqlite: %w", err)
	}
	raw.SetMaxOpenConns(8)
	raw.SetMaxIdleConns(8)

	if err := raw.Ping(); err != nil {
		raw.Close()
		return nil, fmt.Errorf("ping sqlite: %w", err)
	}
	if err := migrate(context.Background(), raw); err != nil {
		raw.Close()
		return nil, err
	}
	return &DB{DB: raw}, nil
}

func migrate(ctx context.Context, raw *sql.DB) error {
	var version int
	if err := raw.QueryRowContext(ctx, "PRAGMA user_version").Scan(&version); err != nil {
		return fmt.Errorf("read user_version: %w", err)
	}
	if version < 1 {
		if _, err := raw.ExecContext(ctx, schemaSQL); err != nil {
			return fmt.Errorf("apply 001_init.sql: %w", err)
		}
		version = 1
	}
	if version < 2 {
		// 002：assets 新增可空 fingerprint 列（老库升级走 ALTER，新库同样依次执行 001→002）。
		if _, err := raw.ExecContext(ctx, schemaV2SQL); err != nil {
			return fmt.Errorf("apply 002_fingerprint.sql: %w", err)
		}
	}
	return nil
}

// WithImmediate 在单个 BEGIN IMMEDIATE 事务中执行 fn。
// WAL 下 IMMEDIATE 会串行化写者，避免并发登记/完成时的竞态。
// fn 返回非 nil 时回滚；任何未提交路径（含 panic）都会回滚。
func (d *DB) WithImmediate(ctx context.Context, fn func(Querier) error) error {
	conn, err := d.Conn(ctx)
	if err != nil {
		return fmt.Errorf("acquire conn: %w", err)
	}
	defer conn.Close()

	if _, err = conn.ExecContext(ctx, "BEGIN IMMEDIATE"); err != nil {
		return fmt.Errorf("begin immediate: %w", err)
	}

	committed := false
	defer func() {
		if !committed {
			_, _ = conn.ExecContext(context.Background(), "ROLLBACK")
		}
	}()

	if err = fn(conn); err != nil {
		return err
	}
	if _, err = conn.ExecContext(ctx, "COMMIT"); err != nil {
		return fmt.Errorf("commit: %w", err)
	}
	committed = true
	return nil
}
