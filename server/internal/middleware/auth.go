// Package middleware 提供认证、限流、日志与异常恢复。
package middleware

import (
	"strings"

	"github.com/gin-gonic/gin"

	"backupserver/internal/apperror"
	"backupserver/internal/db"
	"backupserver/internal/repositories"
	"backupserver/internal/response"
	"backupserver/internal/utils"
)

// ContextKeyDeviceID 是 gin.Context 中传递已认证设备的键。
const ContextKeyDeviceID = "authenticatedDeviceID"

// RequireAuth 校验 Bearer token。服务端只比对 SHA-256，不存明文 token。
// q 为只读查询句柄，与 repository 的签名约定一致；认证查询不参与业务事务。
func RequireAuth(devices repositories.DeviceRepository, q db.Querier) gin.HandlerFunc {
	return func(c *gin.Context) {
		header := c.GetHeader("Authorization")
		if !strings.HasPrefix(header, "Bearer ") {
			response.WriteAppError(c, apperror.Unauthorized())
			c.Abort()
			return
		}
		token := strings.TrimSpace(strings.TrimPrefix(header, "Bearer "))
		if token == "" {
			response.WriteAppError(c, apperror.Unauthorized())
			c.Abort()
			return
		}
		device, err := devices.GetByTokenHash(c.Request.Context(), q, utils.SHA256String(token))
		if err != nil || device == nil {
			response.WriteAppError(c, apperror.Unauthorized())
			c.Abort()
			return
		}
		c.Set(ContextKeyDeviceID, device.ID)
		c.Next()
	}
}

// DeviceID 从上下文取已认证设备 ID；仅在 RequireAuth 之后调用。
func DeviceID(c *gin.Context) string {
	v, _ := c.Get(ContextKeyDeviceID)
	s, _ := v.(string)
	return s
}
