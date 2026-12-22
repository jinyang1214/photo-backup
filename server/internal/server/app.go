// Package server 负责依赖装配：把 config / db / storage / service / routes 组装成 gin.Engine。
// 本文件不含业务逻辑。
package server

import (
	"log/slog"
	"net"
	"time"

	"github.com/gin-gonic/gin"

	"backupserver/internal/auth"
	"backupserver/internal/config"
	"backupserver/internal/db"
	"backupserver/internal/middleware"
	"backupserver/internal/repositories"
	"backupserver/internal/routes"
	"backupserver/internal/services"
	"backupserver/internal/storage"
)

// NewEngine 装配中间件、服务与路由。
func NewEngine(cfg *config.Config, database *db.DB, blobs *storage.BlobStore,
	pairCodes *auth.PairCodeManager, logger *slog.Logger) *gin.Engine {
	gin.SetMode(gin.ReleaseMode)
	engine := gin.New()
	engine.Use(
		middleware.Recovery(logger),
		middleware.RequestLog(logger),
		middleware.CORS(cfg.CORSOrigins),
	)

	svcs := &routes.Services{
		Auth:     services.NewAuthService(database, pairCodes),
		Asset:    services.NewAssetService(database, cfg.SharedLibrary),
		Resource: services.NewResourceService(database, blobs),
		Complete: services.NewCompleteService(database, blobs),
		Content:  services.NewContentService(database, blobs, cfg.SharedLibrary),
		Upload:   services.NewUploadService(database, blobs, cfg.TusMaxSize, cfg.MaxChunkSize),
		Manifest: services.NewManifestService(database),
		Thumbnail: services.NewThumbnailService(database, cfg.ThumbRoot, cfg.SharedLibrary),
		Plan:     services.NewPlanService(database, blobs),
	}

	routes.Register(engine, routes.Deps{
		Services:    svcs,
		Devices:     repositories.DeviceRepository{},
		DB:          database,
		PairLimiter: middleware.NewRateLimiter(10, time.Minute),
		PageSize:    cfg.PageSize,
		ListenPort:  listenPort(cfg.ListenAddr),
	})
	return engine
}

// listenPort 从 LISTEN_ADDR（如 ":8080" / "0.0.0.0:8080"）解析端口，缺省 8080。
func listenPort(listenAddr string) string {
	_, port, err := net.SplitHostPort(listenAddr)
	if err != nil || port == "" {
		return "8080"
	}
	return port
}
