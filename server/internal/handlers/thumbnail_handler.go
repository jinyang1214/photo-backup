package handlers

import (
	"net/http"

	"github.com/gin-gonic/gin"

	"backupserver/internal/middleware"
	"backupserver/internal/response"
	"backupserver/internal/services"
)

// Thumbnail 处理 GET /assets/{assetId}/thumbnail：返回预生成的 640px JPEG 小图。
// 小图按 sha256 命名且不可变，允许长缓存；失败时返回统一错误包络，客户端回退原图下载。
func Thumbnail(svc *services.ThumbnailService) gin.HandlerFunc {
	return func(c *gin.Context) {
		data, appErr := svc.Get(c.Request.Context(), middleware.DeviceID(c), c.Param("assetId"))
		if appErr != nil {
			response.WriteAppError(c, appErr)
			return
		}
		c.Header("Cache-Control", "public, max-age=31536000, immutable")
		c.Data(http.StatusOK, "image/jpeg", data)
	}
}
