# 纯 Go 构建，不需要 CGO（modernc.org/sqlite）
FROM golang:1.22-alpine AS build
WORKDIR /src
COPY go.mod ./
# go.sum 由 go mod download 依据 go.mod 生成（本仓库不含预生成 go.sum）
RUN go mod download
COPY . .
RUN CGO_ENABLED=0 GOOS=linux go build -trimpath -o /out/server ./cmd/server

FROM alpine:3.20
RUN apk add --no-cache ca-certificates tzdata
WORKDIR /app
COPY --from=build /out/server /app/server
RUN mkdir -p /data/blobs /data/staging
ENV LISTEN_ADDR=:8080 \
    DB_PATH=/data/backup.db \
    BLOB_ROOT=/data/blobs \
    STAGING_ROOT=/data/staging
EXPOSE 8080
VOLUME ["/data"]
ENTRYPOINT ["/app/server"]
