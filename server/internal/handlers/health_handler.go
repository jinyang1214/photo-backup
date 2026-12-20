// Package handlers 只做参数解析、service 调用与响应组装，不接触数据库。
package handlers

import (
	"net"
	"net/http"

	"github.com/gin-gonic/gin"
)

// Health 健康检查不属于业务包络，按 openapi /health 返回裸对象。
// lanUrls 附带本机局域网直连地址（http://<rfc1918-ip>:<port>），
// 供已配对客户端在同一 Wi-Fi 下自动切到直连（避免走中继），字段向后兼容可忽略。
func Health(port string) gin.HandlerFunc {
	return func(c *gin.Context) {
		c.JSON(http.StatusOK, gin.H{
			"status":  "ok",
			"version": "1.0.0",
			"lanUrls": lanURLs(port),
		})
	}
}

// lanURLs 枚举本机已启用的私有 IPv4 接口地址，拼成客户端可直连的 HTTP origin。
func lanURLs(port string) []string {
	if port == "" {
		port = "8080"
	}
	addrs, err := net.InterfaceAddrs()
	if err != nil {
		return []string{}
	}
	urls := make([]string, 0, 2)
	for _, a := range addrs {
		ipNet, ok := a.(*net.IPNet)
		if !ok || ipNet.IP == nil {
			continue
		}
		ip4 := ipNet.IP.To4()
		if ip4 == nil || ip4.IsLoopback() || ip4.IsLinkLocalUnicast() {
			continue
		}
		// 仅 RFC1918 局域网段（10/8、172.16/12、192.168/16）；排除 Tailscale 100.x 等非局域网地址。
		if !ip4.IsPrivate() {
			continue
		}
		urls = append(urls, "http://"+ip4.String()+":"+port)
	}
	return urls
}
