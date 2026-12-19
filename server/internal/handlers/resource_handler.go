package handlers

import (
	"io"

	"github.com/gin-gonic/gin"

	"backupserver/internal/apperror"
	"backupserver/internal/middleware"
	"backupserver/internal/models"
	"backupserver/internal/response"
	"backupserver/internal/services"
)

// RegisterResource 处理 POST /assets/{assetId}/resources。
func RegisterResource(svc *services.ResourceService) gin.HandlerFunc {
	return func(c *gin.Context) {
		var req models.RegisterRequest
		if err := c.ShouldBindJSON(&req); err != nil {
			response.WriteAppError(c, apperror.BadRequest("invalid register request: %s", err.Error()))
			return
		}
		result, status, appErr := svc.Register(c.Request.Context(), middleware.DeviceID(c), c.Param("assetId"), &req)
		if appErr != nil {
			response.WriteAppError(c, appErr)
			return
		}
		if status == 201 {
			response.Created(c, result)
			return
		}
		response.OK(c, result)
	}
}

// Complete 处理 PATCH /resources/{resourceId}/complete。
func Complete(svc *services.CompleteService) gin.HandlerFunc {
	return func(c *gin.Context) {
		var req models.CompleteRequest
		if err := c.ShouldBindJSON(&req); err != nil {
			response.WriteAppError(c, apperror.BadRequest("invalid complete request: %s", err.Error()))
			return
		}
		data, appErr := svc.Complete(c.Request.Context(), middleware.DeviceID(c), c.Param("resourceId"), &req)
		if appErr != nil {
			response.WriteAppError(c, appErr)
			return
		}
		response.OK(c, data)
	}
}

// Content 处理 GET /resources/{resourceId}/content，按 Range 流式返回原始字节。
func Content(svc *services.ContentService) gin.HandlerFunc {
	return func(c *gin.Context) {
		result, appErr := svc.Content(c.Request.Context(), middleware.DeviceID(c),
			c.Param("resourceId"), c.GetHeader("Range"), c.GetHeader("If-None-Match"))
		if appErr != nil {
			response.WriteAppError(c, appErr)
			return
		}
		c.Header("ETag", result.ETag)
		c.Header("Accept-Ranges", result.AcceptRanges)
		if result.ContentRange != "" {
			c.Header("Content-Range", result.ContentRange)
		}
		if result.Status == 304 {
			c.Status(304)
			return
		}
		defer result.File.Close()
		reader := io.NewSectionReader(result.File, result.Offset, result.Length)
		c.DataFromReader(result.Status, result.Length, "application/octet-stream", reader, nil)
	}
}
