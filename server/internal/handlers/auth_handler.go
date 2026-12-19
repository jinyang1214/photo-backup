package handlers

import (
	"github.com/gin-gonic/gin"

	"backupserver/internal/apperror"
	"backupserver/internal/models"
	"backupserver/internal/response"
	"backupserver/internal/services"
)

// Pair 处理 POST /auth/pair。
func Pair(svc *services.AuthService) gin.HandlerFunc {
	return func(c *gin.Context) {
		var req models.PairRequest
		if err := c.ShouldBindJSON(&req); err != nil {
			response.WriteAppError(c, apperror.BadRequest("invalid pair request: %s", err.Error()))
			return
		}
		data, appErr := svc.Pair(c.Request.Context(), &req)
		if appErr != nil {
			response.WriteAppError(c, appErr)
			return
		}
		c.Header("Cache-Control", "no-store")
		response.OK(c, data)
	}
}
