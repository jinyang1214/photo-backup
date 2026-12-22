// Package routes 只挂载端点与中间件，不包含任何业务逻辑。
package routes

import (
	"github.com/gin-gonic/gin"

	"backupserver/internal/db"
	"backupserver/internal/handlers"
	"backupserver/internal/middleware"
	"backupserver/internal/repositories"
	"backupserver/internal/services"
)

// Services 聚合全部业务服务，由 internal/server 装配后注入。
type Services struct {
	Auth     *services.AuthService
	Asset    *services.AssetService
	Resource *services.ResourceService
	Complete *services.CompleteService
	Content  *services.ContentService
	Upload   *services.UploadService
	Manifest  *services.ManifestService
	Thumbnail *services.ThumbnailService
	Plan      *services.PlanService
}

// Deps 路由装配所需依赖。
type Deps struct {
	Services    *Services
	Devices     repositories.DeviceRepository
	DB          db.Querier
	PairLimiter *middleware.RateLimiter
	PageSize    int
	// ListenPort 服务端对外监听端口（仅端口号），用于 /health 公告局域网直连地址。
	ListenPort string
}

// Register 挂载全部端点：9 个应用端点 + /health + tus 4 操作。
func Register(engine *gin.Engine, deps Deps) {
	engine.GET("/api/v1/health", handlers.Health(deps.ListenPort))

	v1 := engine.Group("/api/v1")
	v1.POST("/auth/pair", deps.PairLimiter.Limit(), handlers.Pair(deps.Services.Auth))

	// tus 能力探测无需认证；其余 tus 操作遵循 openapi 全局 BearerAuth。
	v1.OPTIONS("/uploads", handlers.TusOptions(deps.Services.Upload))

	authed := v1.Group("")
	authed.Use(middleware.RequireAuth(deps.Devices, deps.DB))
	{
		authed.GET("/assets", handlers.ListAssets(deps.Services.Asset, deps.PageSize))
		authed.GET("/assets/:assetId", handlers.GetAsset(deps.Services.Asset))
		authed.GET("/assets/:assetId/resources", handlers.ListResources(deps.Services.Asset))
		authed.GET("/assets/:assetId/thumbnail", handlers.Thumbnail(deps.Services.Thumbnail))
		authed.POST("/assets/:assetId/resources", handlers.RegisterResource(deps.Services.Resource))
		authed.DELETE("/assets/:assetId", handlers.DeleteAsset(deps.Services.Asset))
		authed.PATCH("/resources/:resourceId/complete", handlers.Complete(deps.Services.Complete))
		authed.GET("/resources/:resourceId/content", handlers.Content(deps.Services.Content))
		authed.GET("/manifest", handlers.Manifest(deps.Services.Manifest, deps.PageSize))
		authed.GET("/stats", handlers.Stats(deps.Services.Manifest))
		authed.POST("/backup/plan", handlers.BackupPlan(deps.Services.Plan))

		authed.POST("/uploads", handlers.TusCreate(deps.Services.Upload))
		authed.HEAD("/uploads/:uploadId", handlers.TusHead(deps.Services.Upload))
		authed.PATCH("/uploads/:uploadId", handlers.TusPatch(deps.Services.Upload))
	}
}
