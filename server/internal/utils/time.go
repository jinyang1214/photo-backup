// Package utils 提供无业务、无副作用的纯工具函数。
package utils

import "time"

// isoLayout 使用固定 9 位纳秒，保证字符串字典序与时间序一致。
// 这是增量游标 since 能直接做字符串比较的前提。
const isoLayout = "2006-01-02T15:04:05.000000000Z"

// FormatISO 把时间格式化为固定宽度 UTC ISO8601。
func FormatISO(t time.Time) string {
	return t.UTC().Format(isoLayout)
}

// NowISO 返回当前 UTC 时间的固定宽度 ISO8601 字符串。
func NowISO() string {
	return FormatISO(time.Now())
}

// NormalizeISO 解析客户端传入的 ISO8601 游标并归一为固定宽度。
// 空串原样返回（表示全量拉取起点）。
func NormalizeISO(s string) (string, error) {
	if s == "" {
		return "", nil
	}
	t, err := time.Parse(time.RFC3339, s)
	if err != nil {
		return "", err
	}
	return FormatISO(t), nil
}
