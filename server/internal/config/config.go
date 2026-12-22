// Package config 从环境变量加载配置，不读取命令行以外的输入。
package config

import (
	"fmt"
	"os"
	"strconv"
	"time"
)

// Config 全部可通过环境变量覆盖，默认值适合本地/NAS 单机部署。
type Config struct {
	ListenAddr   string
	DBPath       string
	BlobRoot     string
	StagingRoot  string
	ThumbRoot    string
	PairCode     string
	PairCodeTTL  time.Duration
	TusMaxSize   int64
	MaxChunkSize int64
	PageSize     int
	LogLevel     string
	CORSOrigins  []string
	// SharedLibrary 家庭共享库：同一服务端上已配对的设备可互相查看/下载彼此的照片
	// （每张资产仍记录上传者 device_id/ownerName；上传、删除等写操作仍只限本人）。
	// 默认开启，可用 SHARED_LIBRARY=0 关闭回到严格设备隔离。
	SharedLibrary bool
}

// Load 读取环境变量并校验取值合法。
func Load() (*Config, error) {
	c := &Config{
		ListenAddr:   env("LISTEN_ADDR", ":8080"),
		DBPath:       env("DB_PATH", "./data/backup.db"),
		BlobRoot:     env("BLOB_ROOT", "./data/blobs"),
		StagingRoot:  env("STAGING_ROOT", "./data/staging"),
		ThumbRoot:    env("THUMB_ROOT", "./data/thumbs"),
		PairCode:     os.Getenv("PAIR_CODE"),
		PairCodeTTL:  5 * time.Minute,
		TusMaxSize:   1 << 40,  // 1 TiB
		MaxChunkSize: 16 << 20, // 16 MiB
		PageSize:     200,
		LogLevel:     env("LOG_LEVEL", "info"),
		CORSOrigins:  []string{env("CORS_ORIGIN", "http://localhost:5173")},
		SharedLibrary: envBool("SHARED_LIBRARY", true),
	}

	if v := os.Getenv("PAIR_CODE_TTL_SECONDS"); v != "" {
		n, err := strconv.Atoi(v)
		if err != nil || n <= 0 {
			return nil, fmt.Errorf("PAIR_CODE_TTL_SECONDS must be positive integer: %q", v)
		}
		c.PairCodeTTL = time.Duration(n) * time.Second
	}
	if v := os.Getenv("TUS_MAX_SIZE"); v != "" {
		n, err := strconv.ParseInt(v, 10, 64)
		if err != nil || n <= 0 {
			return nil, fmt.Errorf("TUS_MAX_SIZE must be positive integer: %q", v)
		}
		c.TusMaxSize = n
	}
	if v := os.Getenv("MAX_CHUNK_SIZE"); v != "" {
		n, err := strconv.ParseInt(v, 10, 64)
		if err != nil || n <= 0 {
			return nil, fmt.Errorf("MAX_CHUNK_SIZE must be positive integer: %q", v)
		}
		c.MaxChunkSize = n
	}
	if v := os.Getenv("PAGE_SIZE"); v != "" {
		n, err := strconv.Atoi(v)
		if err != nil || n <= 0 || n > 1000 {
			return nil, fmt.Errorf("PAGE_SIZE must be in [1,1000]: %q", v)
		}
		c.PageSize = n
	}
	if c.PairCode != "" && (len(c.PairCode) != 6 || !allDigits(c.PairCode)) {
		return nil, fmt.Errorf("PAIR_CODE must be exactly 6 digits")
	}
	return c, nil
}

func env(key, fallback string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return fallback
}

// envBool 解析布尔环境变量：1/true/on/yes 为真，0/false/off/no 为假，其余回退默认值。
func envBool(key string, fallback bool) bool {
	v := os.Getenv(key)
	if v == "" {
		return fallback
	}
	switch v {
	case "1", "true", "TRUE", "True", "on", "ON", "yes", "YES":
		return true
	case "0", "false", "FALSE", "False", "off", "OFF", "no", "NO":
		return false
	}
	return fallback
}

func allDigits(s string) bool {
	for _, r := range s {
		if r < '0' || r > '9' {
			return false
		}
	}
	return true
}
