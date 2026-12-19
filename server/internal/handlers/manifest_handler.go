package handlers

import (
	"github.com/gin-gonic/gin"

	"backupserver/internal/middleware"
	"backupserver/internal/response"
	"backupserver/internal/services"
)

// Manifest 处理 GET /manifest。
func Manifest(svc *services.ManifestService, pageSize int) gin.HandlerFunc {
	return func(c *gin.Context) {
		data, appErr := svc.Manifest(c.Request.Context(), middleware.DeviceID(c), c.Query("since"), pageSize)
		if appErr != nil {
			response.WriteAppError(c, appErr)
			return
		}
		response.OK(c, data)
	}
}

// Stats 处理 GET /stats。
func Stats(svc *services.ManifestService) gin.HandlerFunc {
	return func(c *gin.Context) {
		data, appErr := svc.Stats(c.Request.Context(), middleware.DeviceID(c))
		if appErr != nil {
			response.WriteAppError(c, appErr)
			return
		}
		response.OK(c, data)
	}
}
