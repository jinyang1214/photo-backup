# 个人 iPhone 相册备份系统 - 服务端运行镜像
# 构建上下文为仓库根目录（由 deploy/docker-compose.yml 的 context: .. 指定）。
# 构建命令：cd deploy && docker compose build
# 技术栈锁定：Go 1.22 + gin + modernc.org/sqlite（纯 Go，无 CGO），单二进制。

# ---------- 构建阶段 ----------
FROM golang:1.22-alpine AS build
WORKDIR /src
COPY server/ ./
# 本仓库不含 go.sum；go mod tidy 在构建阶段生成依赖校验文件，需要构建机可访问 Go 模块代理。
RUN go mod tidy
RUN CGO_ENABLED=0 GOOS=linux go build -trimpath -ldflags="-s -w" -o /out/server ./cmd/server

# ---------- 运行阶段 ----------
# alpine 提供 busybox wget 供容器健康检查使用，同时保持极小体积（单二进制 + 基础系统库）。
FROM alpine:3.20 AS runtime
RUN apk add --no-cache ca-certificates tzdata \
    && addgroup -g 10001 -S app \
    && adduser -u 10001 -S -G app -h /app app \
    && mkdir -p /app /data/db /data/blobs/staging \
    && chown -R 10001:10001 /app /data
COPY --from=build --chown=10001:10001 /out/server /app/server

# 最小权限：非 root 运行；compose 可用 PUID/PGID 覆盖为 NAS 上的实际目录属主。
USER 10001:10001
WORKDIR /app

ENV LISTEN_ADDR=":8080" \
    DB_PATH="/data/db/backup.db" \
    BLOB_ROOT="/data/blobs" \
    STAGING_ROOT="/data/blobs/staging" \
    TZ="UTC"

EXPOSE 8080
# /data/db 由 compose 挂 SSD 本地卷；/data/blobs 挂 RAID 存储池，staging 与 blobs 必须同卷。
HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 \
    CMD wget -q -O - http://127.0.0.1:8080/api/v1/health | grep -q '"status":"ok"' || exit 1
ENTRYPOINT ["/app/server"]
