package middleware

import (
	"net/http"
	"strings"

	"github.com/gin-gonic/gin"
)

// CORS 只允许显式配置的来源；生产环境禁止通配符 origin。
// 原生 iOS 客户端不依赖 CORS，此中间件为可选浏览器调试入口保留。
func CORS(allowed []string) gin.HandlerFunc {
	originSet := make(map[string]bool, len(allowed))
	for _, o := range allowed {
		if o != "" && o != "*" {
			originSet[o] = true
		}
	}
	return func(c *gin.Context) {
		origin := c.GetHeader("Origin")
		if originSet[origin] {
			c.Header("Access-Control-Allow-Origin", origin)
			c.Header("Access-Control-Allow-Credentials", "true")
			c.Header("Access-Control-Allow-Headers", "Content-Type, Authorization, Upload-Offset, Upload-Length, Upload-Metadata, Range, If-None-Match, Tus-Resumable")
			c.Header("Access-Control-Allow-Methods", "GET, POST, PATCH, OPTIONS, HEAD")
			c.Header("Access-Control-Max-Age", "86400")
		}
		// 只有浏览器预检（带 Access-Control-Request-Method）才在此短路；
		// tus OPTIONS /uploads 是能力探测，必须继续交给 tus handler。
		if c.Request.Method == http.MethodOptions &&
			originSet[origin] && c.GetHeader("Access-Control-Request-Method") != "" {
			c.Status(http.StatusNoContent)
			c.Abort()
			return
		}
		c.Next()
	}
}

// HasOrigin 供配置校验使用，避免误配通配符。
func HasOrigin(list []string, origin string) bool {
	for _, o := range list {
		if strings.TrimSpace(o) == origin {
			return true
		}
	}
	return false
}
