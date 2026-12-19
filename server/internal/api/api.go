// Package api 是对外暴露的路由装配门面，供服务入口与 httptest 黑盒测试共用。
// 不含业务逻辑：仅把依赖交给 internal/server 装配。
package api

import (
	"log/slog"
	"net/http"
	"os"

	"backupserver/internal/apperror"
	"backupserver/internal/auth"
	"backupserver/internal/config"
	"backupserver/internal/db"
	appserver "backupserver/internal/server"
	"backupserver/internal/storage"
)

// 契约常量（QA BE-ERR-03）。
const (
	CodePairFailed   = apperror.CodePairFailed
	CodeUnauthorized = apperror.CodeUnauthorized
)

// ErrorCodeForHTTP 是 QA BE-ERR-01/02 契约入口。
func ErrorCodeForHTTP(httpStatus int) int { return apperror.ErrorCodeForHTTP(httpStatus) }

// Deps 是 NewRouter 所需的全部依赖。
type Deps struct {
	Config    *config.Config
	DB        *db.DB
	Blobs     *storage.BlobStore
	PairCodes *auth.PairCodeManager
	Logger    *slog.Logger
}

// NewRouter 装配全部端点（9 应用端点 + /health + tus 4 操作）并返回 http.Handler。
func NewRouter(deps Deps) http.Handler {
	cfg := deps.Config
	if cfg == nil {
		cfg = &config.Config{
			ListenAddr:   ":8080",
			TusMaxSize:   1 << 40,
			MaxChunkSize: 16 << 20,
			PageSize:     200,
			CORSOrigins:  []string{"http://localhost:5173"},
		}
	}
	logger := deps.Logger
	if logger == nil {
		logger = slog.New(slog.NewTextHandler(os.Stderr, nil))
	}
	return appserver.NewEngine(cfg, deps.DB, deps.Blobs, deps.PairCodes, logger)
}
