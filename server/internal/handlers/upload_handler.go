package handlers

import (
	"net/http"
	"strconv"
	"strings"

	"github.com/gin-gonic/gin"

	"backupserver/internal/apperror"
	"backupserver/internal/middleware"
	"backupserver/internal/response"
	"backupserver/internal/services"
)

// TusOptions 处理 OPTIONS /uploads，返回 tus 2.0 能力声明。
func TusOptions(svc *services.UploadService) gin.HandlerFunc {
	return func(c *gin.Context) {
		cap := svc.Options()
		c.Header("Tus-Resumable", cap.TusResumable)
		c.Header("Tus-Version", cap.TusVersion)
		c.Header("Tus-Max-Size", strconv.FormatInt(cap.TusMaxSize, 10))
		c.Header("Tus-Extension", cap.TusExtension)
		c.Status(http.StatusNoContent)
	}
}

// TusCreate 处理 POST /uploads（tus 客户端兼容入口）。
func TusCreate(svc *services.UploadService) gin.HandlerFunc {
	return func(c *gin.Context) {
		length, err := strconv.ParseInt(c.GetHeader("Upload-Length"), 10, 64)
		if err != nil {
			response.WriteAppError(c, apperror.BadRequest("invalid Upload-Length header"))
			return
		}
		meta, err := services.ParseMetadata(c.GetHeader("Upload-Metadata"))
		if err != nil {
			response.WriteAppError(c, apperror.BadRequest("invalid Upload-Metadata header"))
			return
		}
		tusID, appErr := svc.Create(c.Request.Context(), middleware.DeviceID(c), length, meta)
		if appErr != nil {
			response.WriteAppError(c, appErr)
			return
		}
		c.Header("Location", "/api/v1/uploads/"+tusID)
		c.Header("Tus-Resumable", "2.0.0")
		c.Status(http.StatusCreated)
	}
}

// TusHead 处理 HEAD /uploads/{uploadId}，返回服务端权威 offset。
func TusHead(svc *services.UploadService) gin.HandlerFunc {
	return func(c *gin.Context) {
		info, appErr := svc.Head(c.Request.Context(), middleware.DeviceID(c), c.Param("uploadId"))
		if appErr != nil {
			response.WriteAppError(c, appErr)
			return
		}
		c.Header("Upload-Offset", strconv.FormatInt(info.Offset, 10))
		c.Header("Upload-Length", strconv.FormatInt(info.Length, 10))
		c.Header("Tus-Resumable", info.TusResumable)
		c.Header("Cache-Control", "no-store")
		c.Status(http.StatusOK)
	}
}

// TusPatch 处理 PATCH /uploads/{uploadId}，追加原始字节分片。
func TusPatch(svc *services.UploadService) gin.HandlerFunc {
	return func(c *gin.Context) {
		contentType := c.GetHeader("Content-Type")
		if !strings.HasPrefix(contentType, "application/offset+octet-stream") {
			response.WriteAppError(c, apperror.BadRequest("Content-Type must be application/offset+octet-stream"))
			return
		}
		offset, err := strconv.ParseInt(c.GetHeader("Upload-Offset"), 10, 64)
		if err != nil || offset < 0 {
			response.WriteAppError(c, apperror.BadRequest("invalid Upload-Offset header"))
			return
		}
		// net/http 已解析 Content-Length 到 Request.ContentLength，这里以它为权威值。
		length := c.Request.ContentLength
		if length <= 0 {
			response.WriteAppError(c, apperror.BadRequest("invalid Content-Length header"))
			return
		}
		newOffset, appErr := svc.Patch(c.Request.Context(), middleware.DeviceID(c), c.Param("uploadId"),
			offset, length, c.Request.Body)
		if appErr != nil {
			response.WriteAppError(c, appErr)
			return
		}
		c.Header("Upload-Offset", strconv.FormatInt(newOffset, 10))
		c.Header("Tus-Resumable", "2.0.0")
		c.Status(http.StatusNoContent)
	}
}
