#!/usr/bin/env bash
# ==============================================================================
# 端到端验收脚本 — 个人 iPhone 相册备份系统 v1.0
# 依据：docs/SPEC.md §12 端到端验证步骤（六步）；docs/openapi.yaml；AC-01~14。
#
# 用途：在目标环境（NAS Docker 已启动）跑核心成功流 + 关键错误流。
# 覆盖：health → pair → 登记双资源 → 部分备份态(AC-09) → 齐备转ready → 还原Range(AC-02) → stats(AC-08) → 错误流。
#
# 环境要求：curl、jq、bash 4+；服务端 docker compose up -d 已就绪。
# 用法：
#   BASE_URL=https://nas.local/api/v1 PAIR_CODE=482913 ./verify.sh
#   TOKEN=<已有token> BASE_URL=... ./verify.sh      # 跳过配对步骤
# 退出码：0 全部断言通过；非0 任一步失败（fail-fast）。
#
# 注意：本脚本是"可执行验收资产"，不是已通过的测试报告。必须在目标环境实际运行并留存输出。
#    真机 Live Photo 长按验证（AC-01/02）不在本脚本覆盖范围，见 tests/ios/LivePhotoRoundTripTests.swift。
# ==============================================================================
set -euo pipefail

BASE_URL="${BASE_URL:-http://localhost:8080/api/v1}"
PAIR_CODE="${PAIR_CODE:-482913}"
DEVICE_NAME="${DEVICE_NAME:-QA-iPhone}"
TOKEN="${TOKEN:-}"
ARTIFACT_DIR="${ARTIFACT_DIR:-./verify-artifacts}"
PASS_COUNT=0
FAIL_COUNT=0

mkdir -p "$ARTIFACT_DIR"

# ---------- 工具函数 ----------
log()  { printf '\033[0;36m[E2E]\033[0m %s\n' "$*"; }
ok()   { PASS_COUNT=$((PASS_COUNT+1)); printf '\033[0;32m  PASS\033[0m %s\n' "$*"; }
fail() { FAIL_COUNT=$((FAIL_COUNT+1)); printf '\033[0;31m  FAIL\033[0m %s\n' "$*" >&2; }

assert_eq() {
  local desc="$1" expected="$2" actual="$3"
  if [[ "$expected" == "$actual" ]]; then ok "$desc (=$actual)"; else fail "$desc: expected=$expected actual=$actual"; fi
}
assert_contains() {
  local desc="$1" needle="$2" haystack="$3"
  if [[ "$haystack" == *"$needle"* ]]; then ok "$desc (contains '$needle')"; else fail "$desc: '$needle' not found in: ${haystack:0:200}"; fi
}

# 从响应提取 HTTP code + body；用文件避免管道丢失变量
http_get()  { curl -sS --max-time 30 -w '\n%{http_code}' "$@"; }
status_of() { printf '%s' "$1" | tail -n1; }
body_of()   { printf '%s' "$1" | sed '$d'; }

# 带 token 的 GET/POST
auth_get()  { curl -sS --max-time 30 -w '\n%{http_code}' -H "Authorization: Bearer $TOKEN" "$@"; }
json_post() { curl -sS --max-time 30 -w '\n%{http_code}' -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' -d "$2" "$1"; }
json_patch(){ curl -sS --max-time 30 -w '\n%{http_code}' -X PATCH -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' -d "$2" "$1"; }

fail_fast_gate() {
  if [[ "$FAIL_COUNT" -gt 0 ]]; then
    printf '\n\033[0;31m硬断言失败 %d 项，终止（fail-fast）。\033[0m\n' "$FAIL_COUNT" >&2
    exit 1
  fi
}

# ==============================================================================
# 步骤 1：健康检查（SPEC §12 步骤1）
# 契约依据：SPEC §12 原文 curl -f http://localhost:8080/api/v1/health；
#           routes.go:34 注册 engine.GET("/api/v1/health")；
#           openapi.yaml servers base=/api/v1 + path=/health → 完整路径 /api/v1/health。
# BASE_URL 已含 /api/v1，故直接拼 /health，禁止再剥 base path。
# ==============================================================================
log "步骤1: 健康检查"
R=$(http_get "$BASE_URL/health")
S=$(status_of "$R"); B=$(body_of "$R")
echo "$B" > "$ARTIFACT_DIR/01-health.json"
assert_eq "E2E-01 /health 状态" "200" "$S"
assert_contains "E2E-01 /health status=ok" '"status":"ok"' "$(printf '%s' "$B" | tr -d ' \n')"
fail_fast_gate

# ==============================================================================
# 步骤 2：设备配对 /auth/pair（SPEC §12 步骤2；AC-05 鉴权基础）
# ==============================================================================
if [[ -z "$TOKEN" ]]; then
  log "步骤2: 设备配对"
  R=$(http_get -X POST -H 'Content-Type: application/json' \
      -d "{\"pairCode\":\"$PAIR_CODE\",\"deviceName\":\"$DEVICE_NAME\"}" \
      "$BASE_URL/auth/pair")
  S=$(status_of "$R"); B=$(body_of "$R")
  echo "$B" > "$ARTIFACT_DIR/02-pair.json"
  assert_eq "E2E-02 配对状态" "200" "$S"
  TOKEN=$(printf '%s' "$B" | jq -r '.data.token // empty')
  if [[ -z "$TOKEN" || "$TOKEN" == "null" ]]; then fail "E2E-02 未取得 token"; else ok "E2E-02 取得 token"; fi
  fail_fast_gate
else
  log "步骤2: 使用注入的 TOKEN（跳过配对）"
fi

# 辅助：从响应体取 code
code_of() { printf '%s' "$1" | jq -r '.code // empty'; }

# ==============================================================================
# 步骤 3：登记实况双资源（SPEC §12 步骤3；AC-01）
# assetId 用固定 UUID 便于幂等重跑
# ==============================================================================
log "步骤3: 登记实况 photo + pairedVideo"
ASSET_ID="${ASSET_ID:-e2e-live-0001}"

# 真实字节夹具：complete 由服务端对 staging 原始字节复算 SHA-256（零丢失闸门），
# 登记的 sha256 必须来自真实字节，且 complete 前必须先经 tus PATCH 上传到位。
# 此处仅替换占位哈希与占位尺寸，不改动任何断言。
PHOTO_BYTES="${PHOTO_BYTES:-2048}"
VIDEO_BYTES="${VIDEO_BYTES:-2048}"
PHOTO_FILE="$ARTIFACT_DIR/photo.bin"
VIDEO_FILE="$ARTIFACT_DIR/video.bin"
head -c "$PHOTO_BYTES" /dev/zero | tr '\0' 'P' > "$PHOTO_FILE"
head -c "$VIDEO_BYTES" /dev/zero | tr '\0' 'V' > "$VIDEO_FILE"
SHA_PHOTO="$(sha256sum "$PHOTO_FILE" | awk '{print $1}')"
SHA_VIDEO="$(sha256sum "$VIDEO_FILE" | awk '{print $1}')"
SIZE_PHOTO="$PHOTO_BYTES"
SIZE_VIDEO="$VIDEO_BYTES"

R=$(json_post "$BASE_URL/assets/$ASSET_ID/resources" \
    "{\"type\":\"photo\",\"size\":$SIZE_PHOTO,\"sha256\":\"$SHA_PHOTO\"}")
S=$(status_of "$R"); B=$(body_of "$R")
echo "$B" > "$ARTIFACT_DIR/03a-register-photo.json"
# 201 新建 或 200 幂等命中均可接受（重跑场景）
if [[ "$S" == "201" || "$S" == "200" ]]; then ok "E2E-03 登记 photo 状态=$S"; else fail "E2E-03 登记 photo 状态=$S"; fi
RID_PHOTO=$(printf '%s' "$B" | jq -r '.data.resource.id // empty')

R=$(json_post "$BASE_URL/assets/$ASSET_ID/resources" \
    "{\"type\":\"pairedVideo\",\"size\":$SIZE_VIDEO,\"sha256\":\"$SHA_VIDEO\"}")
S=$(status_of "$R"); B=$(body_of "$R")
echo "$B" > "$ARTIFACT_DIR/03b-register-video.json"
if [[ "$S" == "201" || "$S" == "200" ]]; then ok "E2E-03 登记 pairedVideo 状态=$S"; else fail "E2E-03 登记 pairedVideo 状态=$S"; fi
RID_VIDEO=$(printf '%s' "$B" | jq -r '.data.resource.id // empty')
fail_fast_gate

# 说明：服务端 complete 会校验 tus 会话 offset 并对 staging 原始字节复算 SHA-256，
#       故步骤 3b 必须先经 tus PATCH 把真实字节上传到权威 offset，再调用 complete。
#       本脚本自带这一步，不依赖外部 tus 客户端预置数据。
TUS_READY="${TUS_READY:-1}"   # 设为 0 可跳过上传与 complete（仅验证登记与部分态）

# ==============================================================================
# 步骤 3b：tus PATCH 上传 photo 原始字节（AC-03；complete 的前置条件）
# ==============================================================================
log "步骤3b: tus PATCH 上传 photo 原始字节"
if [[ "$TUS_READY" == "1" ]]; then
  UPLOAD_PHOTO=$(printf '%s' "$(cat "$ARTIFACT_DIR/03a-register-photo.json")" | jq -r '.data.uploadUrl // empty')
  case "$UPLOAD_PHOTO" in
    http*) FULL_UPLOAD="$UPLOAD_PHOTO" ;;
    *)     FULL_UPLOAD="${BASE_URL%/api/v1}$UPLOAD_PHOTO" ;;
  esac
  TS=$(curl -sS --max-time 30 -o /dev/null -w '%{http_code}' -X PATCH "$FULL_UPLOAD" \
      -H "Authorization: Bearer $TOKEN" \
      -H 'Content-Type: application/offset+octet-stream' \
      -H 'Upload-Offset: 0' \
      --data-binary "@$PHOTO_FILE")
  assert_eq "E2E-03b tus PATCH 状态" "204" "$TS"
  fail_fast_gate
else
  log "  跳过 tus PATCH（TUS_READY=0）"
fi

# ==============================================================================
# 步骤 4：关键错误流 — 只完成静态图，asset 必须 partial（SPEC §12 步骤4；AC-09）
# ==============================================================================
log "步骤4: 部分备份态验证（只完成 photo）"
if [[ "$TUS_READY" == "1" && -n "$RID_PHOTO" ]]; then
  R=$(json_patch "$BASE_URL/resources/$RID_PHOTO/complete" \
      "{\"uploadedSize\":$SIZE_PHOTO,\"checksum\":\"$SHA_PHOTO\"}")
  S=$(status_of "$R"); B=$(body_of "$R")
  echo "$B" > "$ARTIFACT_DIR/04-complete-photo.json"
  assert_eq "E2E-04 complete photo 状态" "200" "$S"
  ST=$(printf '%s' "$B" | jq -r '.data.status // empty')
  assert_eq "E2E-04 只齐一资源应 partial（AC-09）" "partial" "$ST"
  IL=$(printf '%s' "$B" | jq -r '.data.isLive // empty')
  assert_eq "E2E-04 仍为实况不降级（AC-09）" "true" "$IL"
else
  log "  跳过 complete（TUS_READY=0 或无 resourceId）"
fi
fail_fast_gate

# ==============================================================================
# 步骤 4b：complete 错误流 — 错误 checksum 返回 422 + code 42200（AC-09 校验）
# ==============================================================================
log "步骤4b: 校验失败错误流"
if [[ -n "$RID_VIDEO" ]]; then
  R=$(json_patch "$BASE_URL/resources/$RID_VIDEO/complete" \
      "{\"uploadedSize\":$SIZE_VIDEO,\"checksum\":\"$(printf 'f%.0s' {1..64})\"}")
  S=$(status_of "$R"); B=$(body_of "$R")
  echo "$B" > "$ARTIFACT_DIR/04b-complete-bad-checksum.json"
  assert_eq "E2E-04b 错误 checksum 状态" "422" "$S"
  assert_eq "E2E-04b 错误码" "42200" "$(code_of "$B")"
fi
fail_fast_gate

# ==============================================================================
# 步骤 5：还原流 Range 206（SPEC §12 步骤5；AC-02）
# ==============================================================================
log "步骤5: Range 下载 206/416/304"
if [[ -n "$RID_PHOTO" ]]; then
  R=$(curl -sS --max-time 30 -D - -o "$ARTIFACT_DIR/05-range.bin" \
      -H "Authorization: Bearer $TOKEN" -H 'Range: bytes=0-1023' \
      "$BASE_URL/resources/$RID_PHOTO/content")
  HDR=$(printf '%s' "$R" | head -n 20)
  S=$(printf '%s' "$R" | grep -iE '^HTTP/' | tail -n1 | awk '{print $2}' | tr -d '\r')
  assert_eq "E2E-05 Range 状态" "206" "$S"
  assert_contains "E2E-05 Content-Range 存在" "content-range:" "$(printf '%s' "$HDR" | tr 'A-Z' 'a-z')"
  assert_contains "E2E-05 Accept-Ranges" "accept-ranges: bytes" "$(printf '%s' "$HDR" | tr 'A-Z' 'a-z')"
  assert_contains "E2E-05 ETag 加双引号" 'etag: "' "$(printf '%s' "$HDR" | tr 'A-Z' 'a-z')"

  # 416 越界
  R416=$(curl -sS --max-time 30 -o /dev/null -w '%{http_code}' \
      -H "Authorization: Bearer $TOKEN" -H 'Range: bytes=999999999-' \
      "$BASE_URL/resources/$RID_PHOTO/content")
  assert_eq "E2E-05 越界 Range 416" "416" "$R416"

  # 304：用上一步 ETag 作 If-None-Match
  ETAG=$(printf '%s' "$HDR" | grep -i '^etag:' | head -n1 | sed 's/^[Ee][Tt][Aa][Gg]: *//' | tr -d '\r')
  if [[ -n "$ETAG" ]]; then
    R304=$(curl -sS --max-time 30 -o /dev/null -w '%{http_code}' \
        -H "Authorization: Bearer $TOKEN" -H "If-None-Match: $ETAG" \
        "$BASE_URL/resources/$RID_PHOTO/content")
    assert_eq "E2E-05 ETag 命中 304" "304" "$R304"
  fi
fi
fail_fast_gate

# ==============================================================================
# 步骤 6：校验报告 /stats（SPEC §12 步骤6；AC-08/AC-10）
# ==============================================================================
log "步骤6: 校验报告 /stats"
R=$(auth_get "$BASE_URL/stats")
S=$(status_of "$R"); B=$(body_of "$R")
echo "$B" > "$ARTIFACT_DIR/06-stats.json"
assert_eq "E2E-06 stats 状态" "200" "$S"
for field in assetCount livePhotoCount readyCount partialCount failedCount sizeBytes; do
  if printf '%s' "$B" | jq -e ".data.$field != null" >/dev/null 2>&1; then
    ok "E2E-06 stats 含 $field（AC-08）"
  else
    fail "E2E-06 stats 缺 $field（AC-08）"
  fi
done
fail_fast_gate

# ==============================================================================
# 步骤 7：安全错误流 — 未认证 401 + 越权/不存在 404（BE-API-02/07）
# ==============================================================================
log "步骤7: 安全错误流"
R401=$(curl -sS --max-time 30 -o "$ARTIFACT_DIR/07-unauth.json" -w '%{http_code}' "$BASE_URL/assets")
assert_eq "E2E-07 未认证 401" "401" "$R401"
R404=$(curl -sS --max-time 30 -o "$ARTIFACT_DIR/07-notfound.json" -w '%{http_code}' \
       -H "Authorization: Bearer $TOKEN" "$BASE_URL/assets/no-such-asset-e2e")
assert_eq "E2E-07 不存在资产 404" "404" "$R404"
fail_fast_gate

# ==============================================================================
# 步骤 8：tus HEAD offset（AC-03）
# ==============================================================================
log "步骤8: tus HEAD offset（若服务端返回 uploadUrl）"
# photo 的 tus 会话已在 complete 成功后删除，改用仍未完成（校验失败 422）的 video 会话做 HEAD。
UPLOAD_URL=$(printf '%s' "$(cat "$ARTIFACT_DIR/03b-register-video.json")" | jq -r '.data.uploadUrl // empty')
if [[ -n "$UPLOAD_URL" && "$UPLOAD_URL" != "null" ]]; then
  case "$UPLOAD_URL" in
    http*) FULL_URL="$UPLOAD_URL" ;;
    *)     FULL_URL="${BASE_URL%/api/v1}$UPLOAD_URL" ;;
  esac
  RH=$(curl -sS --max-time 30 -D - -o /dev/null -I -H "Authorization: Bearer $TOKEN" "$FULL_URL")
  SH=$(printf '%s' "$RH" | grep -iE '^HTTP/' | tail -n1 | awk '{print $2}' | tr -d '\r')
  assert_eq "E2E-08 tus HEAD 状态" "200" "$SH"
  assert_contains "E2E-08 HEAD 带 Upload-Offset" "upload-offset:" "$(printf '%s' "$RH" | tr 'A-Z' 'a-z')"
  assert_contains "E2E-08 HEAD no-store" "cache-control: no-store" "$(printf '%s' "$RH" | tr 'A-Z' 'a-z')"
else
  log "  无 uploadUrl（可能秒传去重），跳过 tus HEAD"
fi

# ==============================================================================
# 步骤 9：视频资产上传备份全链路（VIDEO-01~09）
# 验证「视频也能像照片一样备份」：.video 登记 → tus 上传 → complete → ready
# → /content 下载字节 SHA-256 一致。服务端底层逻辑零改动，纯客户端契约验证。
# 依据：schema resources.type 含 'video'；models.IsRequiredType(video)=true；
#       PhotoExporter 的 asset.mediaType == .video 分支；ADR-012。
# ==============================================================================
log "步骤9: 视频资产上传备份全链路"
VIDEO_ASSET_ID="${VIDEO_ASSET_ID:-e2e-video-0001}"
MOVIE_BYTES="${MOVIE_BYTES:-3072}"
MOVIE_FILE="$ARTIFACT_DIR/movie.bin"
# 内容用 'M' 与 photo('P')/pairedVideo('V') 区分，避免秒传去重跳过 tus 会话。
head -c "$MOVIE_BYTES" /dev/zero | tr '\0' 'M' > "$MOVIE_FILE"
SHA_MOVIE="$(sha256sum "$MOVIE_FILE" | awk '{print $1}')"

R=$(json_post "$BASE_URL/assets/$VIDEO_ASSET_ID/resources" \
    "{\"type\":\"video\",\"size\":$MOVIE_BYTES,\"sha256\":\"$SHA_MOVIE\",\"isLive\":false,\"localIdentifier\":\"e2e-movie-local-0001\"}")
S=$(status_of "$R"); B=$(body_of "$R")
echo "$B" > "$ARTIFACT_DIR/09a-register-movie.json"
if [[ "$S" == "201" || "$S" == "200" ]]; then ok "VIDEO-01 登记 video 状态=$S"; else fail "VIDEO-01 登记 video 状态=$S"; fi
RID_MOVIE=$(printf '%s' "$B" | jq -r '.data.resource.id // empty')
assert_eq "VIDEO-02 资源类型为 video" "video" "$(printf '%s' "$B" | jq -r '.data.resource.type // empty')"
assert_eq "VIDEO-03 video 为必需资源" "true" "$(printf '%s' "$B" | jq -r '.data.resource.isRequired // empty')"
fail_fast_gate

UPLOAD_MOVIE=$(printf '%s' "$B" | jq -r '.data.uploadUrl // empty')
if [[ -n "$UPLOAD_MOVIE" && "$UPLOAD_MOVIE" != "null" ]]; then
  case "$UPLOAD_MOVIE" in
    http*) FULL_MOVIE_UPLOAD="$UPLOAD_MOVIE" ;;
    *)     FULL_MOVIE_UPLOAD="${BASE_URL%/api/v1}$UPLOAD_MOVIE" ;;
  esac
  TMS=$(curl -sS --max-time 30 -o /dev/null -w '%{http_code}' -X PATCH "$FULL_MOVIE_UPLOAD" \
      -H "Authorization: Bearer $TOKEN" \
      -H 'Content-Type: application/offset+octet-stream' \
      -H 'Upload-Offset: 0' \
      --data-binary "@$MOVIE_FILE")
  assert_eq "VIDEO-04 tus PATCH 上传视频字节" "204" "$TMS"
  fail_fast_gate
else
  fail "VIDEO-04 未取得 video 的 uploadUrl（意外秒传）"
  fail_fast_gate
fi

R=$(json_patch "$BASE_URL/resources/$RID_MOVIE/complete" \
    "{\"uploadedSize\":$MOVIE_BYTES,\"checksum\":\"$SHA_MOVIE\"}")
S=$(status_of "$R"); B=$(body_of "$R")
echo "$B" > "$ARTIFACT_DIR/09b-complete-movie.json"
assert_eq "VIDEO-05 complete video 状态" "200" "$S"
assert_eq "VIDEO-06 单个 video 齐备即 ready（不误判为 Live Photo）" "ready" \
          "$(printf '%s' "$B" | jq -r '.data.status // empty')"
assert_eq "VIDEO-07 视频资产 isLive=false" "false" "$(printf '%s' "$B" | jq -r '.data.isLive // empty')"
fail_fast_gate

R=$(curl -sS --max-time 30 -o "$ARTIFACT_DIR/09c-download-movie.bin" -w '%{http_code}' \
    -H "Authorization: Bearer $TOKEN" "$BASE_URL/resources/$RID_MOVIE/content")
assert_eq "VIDEO-08 下载视频原始字节状态" "200" "$R"
SHADL="$(sha256sum "$ARTIFACT_DIR/09c-download-movie.bin" | awk '{print $1}')"
assert_eq "VIDEO-09 下载字节 SHA-256 与原件一致（零丢失）" "$SHA_MOVIE" "$SHADL"
fail_fast_gate

# ==============================================================================
# 汇总
# ==============================================================================
printf '\n========================================\n'
printf 'E2E 结果：PASS=%d  FAIL=%d\n' "$PASS_COUNT" "$FAIL_COUNT"
printf '产物目录：%s\n' "$ARTIFACT_DIR"
printf '========================================\n'
if [[ "$FAIL_COUNT" -gt 0 ]]; then
  printf '\033[0;31m端到端验收未通过。\033[0m\n' >&2
  exit 1
fi
printf '\033[0;32m端到端 HTTP 验收断言全部通过。\033[0m\n'
printf '提醒：真机 Live Photo 长按（AC-01/02）与 NAS 部署、Tailscale 外网需另行验证，见 tests/README.md。\n'
