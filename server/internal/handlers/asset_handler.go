package handlers

import (
	"github.com/gin-gonic/gin"

	"backupserver/internal/middleware"
	"backupserver/internal/response"
	"backupserver/internal/services"
)

// ListAssets 处理 GET /assets。
func ListAssets(svc *services.AssetService, pageSize int) gin.HandlerFunc {
	return func(c *gin.Context) {
		data, appErr := svc.List(c.Request.Context(), middleware.DeviceID(c), c.Query("since"), pageSize)
		if appErr != nil {
			response.WriteAppError(c, appErr)
			return
		}
		response.OK(c, data)
	}
}

// GetAsset 处理 GET /assets/{assetId}。
func GetAsset(svc *services.AssetService) gin.HandlerFunc {
	return func(c *gin.Context) {
		data, appErr := svc.Get(c.Request.Context(), middleware.DeviceID(c), c.Param("assetId"))
		if appErr != nil {
			response.WriteAppError(c, appErr)
			return
		}
		response.OK(c, data)
	}
}

// DeleteAsset 处理 DELETE /assets/{assetId}：从云空间删除该资产（物理删除资源记录，不可恢复）。
func DeleteAsset(svc *services.AssetService) gin.HandlerFunc {
	return func(c *gin.Context) {
		if appErr := svc.Delete(c.Request.Context(), middleware.DeviceID(c), c.Param("assetId")); appErr != nil {
			response.WriteAppError(c, appErr)
			return
		}
		response.OK(c, gin.H{"deleted": true})
	}
}

// ListResources 处理 GET /assets/{assetId}/resources。
func ListResources(svc *services.AssetService) gin.HandlerFunc {
	return func(c *gin.Context) {
		data, appErr := svc.ListResources(c.Request.Context(), middleware.DeviceID(c), c.Param("assetId"))
		if appErr != nil {
			response.WriteAppError(c, appErr)
			return
		}
		response.OK(c, data)
	}
}
