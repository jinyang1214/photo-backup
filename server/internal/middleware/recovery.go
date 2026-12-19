package middleware

import (
	"log/slog"
	"net/http"

	"github.com/gin-gonic/gin"

	"backupserver/internal/apperror"
	"backupserver/internal/response"
)

// Recovery 捕获 panic，返回统一 500 包络且不向客户端暴露堆栈细节。
func Recovery(logger *slog.Logger) gin.HandlerFunc {
	return func(c *gin.Context) {
		defer func() {
			if recovered := recover(); recovered != nil {
				logger.Error("panic recovered", "value", recovered, "path", c.FullPath())
				if !c.Writer.Written() {
					response.WriteAppError(c, &apperror.AppError{
						HTTPStatus: http.StatusInternalServerError,
						Code:       apperror.CodeInternal,
						Message:    "internal server error",
					})
				}
				c.Abort()
			}
		}()
		c.Next()
	}
}
