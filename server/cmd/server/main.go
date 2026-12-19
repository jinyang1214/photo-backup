// Command server 是个人 iPhone 相册备份系统的 HTTP 服务入口。
// 只做资源初始化、引擎装配与优雅关闭，不包含业务逻辑。
package main

import (
	"context"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"backupserver/internal/auth"
	"backupserver/internal/config"
	"backupserver/internal/db"
	appserver "backupserver/internal/server"
	"backupserver/internal/storage"
)

func main() {
	cfg, err := config.Load()
	if err != nil {
		slog.Error("load config failed", "error", err)
		os.Exit(1)
	}

	level := slog.LevelInfo
	if cfg.LogLevel == "debug" {
		level = slog.LevelDebug
	}
	logger := slog.New(slog.NewJSONHandler(os.Stdout, &slog.HandlerOptions{Level: level}))

	database, err := db.Open(cfg.DBPath)
	if err != nil {
		logger.Error("open database failed", "error", err)
		os.Exit(1)
	}
	defer database.Close()

	blobs, err := storage.New(cfg.BlobRoot, cfg.StagingRoot)
	if err != nil {
		logger.Error("init blob store failed", "error", err)
		os.Exit(1)
	}

	pairCodes := auth.New(cfg.PairCode, cfg.PairCodeTTL)
	logger.Info("one-time pairing code",
		"code", pairCodes.CurrentCode(),
		"expires_at", pairCodes.ExpiresAt().Format(time.RFC3339))

	engine := appserver.NewEngine(cfg, database, blobs, pairCodes, logger)
	httpServer := &http.Server{
		Addr:              cfg.ListenAddr,
		Handler:           engine,
		ReadHeaderTimeout: 10 * time.Second,
	}

	go func() {
		logger.Info("server listening", "addr", cfg.ListenAddr)
		if err := httpServer.ListenAndServe(); err != nil && err != http.ErrServerClosed {
			logger.Error("server stopped unexpectedly", "error", err)
			os.Exit(1)
		}
	}()

	quit := make(chan os.Signal, 1)
	signal.Notify(quit, syscall.SIGINT, syscall.SIGTERM)
	<-quit

	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	if err := httpServer.Shutdown(ctx); err != nil {
		logger.Error("graceful shutdown failed", "error", err)
	}
	logger.Info("server stopped")
}
