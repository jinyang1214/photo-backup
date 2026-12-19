#!/usr/bin/env bash
# ==============================================================================
# 部署后自检脚本 - 个人 iPhone 相册备份系统 v1.0
# 依据：docs/openapi.yaml、docs/SPEC.md 第 12 节、server/internal/routes/routes.go
# 覆盖：health、配对、tus OPTIONS、Range 下载、stats、未认证 401。
# 性质：可执行自检资产，不是已通过的测试报告。必须在目标 NAS 或可访问 NAS 的开发机上实际运行。
#
# 依赖：bash 4+、curl、sed、grep、awk、tr。不依赖 jq，便于在 NAS 与开发机直接运行。
# 用法：
#   BASE_URL=http://192.168.1.10:8080/api/v1 PAIR_CODE=482913 ./VERIFY-DEPLOY.sh
#   TOKEN=<已有token> BASE_URL=... ./VERIFY-DEPLOY.sh        # 跳过配对步骤
#   RANGE_RESOURCE_ID=<已ready资源id> BASE_URL=... ./VERIFY-DEPLOY.sh
#   set -a; . ./.env; set +a; ./VERIFY-DEPLOY.sh             # 从 .env 导入 BASE_URL/DEVICE_NAME
# 退出码：0 表示全部硬断言通过；非 0 表示首项失败即终止（fail-fast）。
# 说明：全新部署尚无 ready 资源时，Range 206 检查记为 SKIP，首次备份完成后须复跑。
#       若前置自签 HTTPS 反向代理，可设 CURL_INSECURE=1 临时跳过证书校验。
# 输出：纯文字，无颜色转义、无 emoji、无装饰符号。
# ==============================================================================
set -euo pipefail

BASE_URL="${BASE_URL:-http://127.0.0.1:8080/api/v1}"
BASE_URL="${BASE_URL%/}"
PAIR_CODE="${PAIR_CODE:-}"
DEVICE_NAME="${DEVICE_NAME:-NAS-Verify}"
TOKEN="${TOKEN:-}"
RANGE_RESOURCE_ID="${RANGE_RESOURCE_ID:-}"
CURL_INSECURE="${CURL_INSECURE:-0}"
TIMEOUT="${TIMEOUT:-30}"

CURL_OPTS=(-sS --max-time "$TIMEOUT")
if [[ "$CURL_INSECURE" == "1" ]]; then
  CURL_OPTS+=(-k)
fi

PASS_COUNT=0
SKIP_COUNT=0

step() { printf '[CHECK] %s\n' "$1"; }
pass() { PASS_COUNT=$((PASS_COUNT + 1)); printf '[PASS] %s\n' "$1"; }
skip() { SKIP_COUNT=$((SKIP_COUNT + 1)); printf '[SKIP] %s\n' "$1"; }
fail() {
  printf '[FAIL] %s\n' "$1" >&2
  printf 'RESULT FAIL (fail-fast) PASS=%d SKIP=%d\n' "$PASS_COUNT" "$SKIP_COUNT" >&2
  exit 1
}

# 请求并把 HTTP 状态码追加为最后一行；调用方用 || fail 保护以便输出明确失败信息。
req() { curl "${CURL_OPTS[@]}" -w '\n%{http_code}' "$@" || return 1; }
auth_get() { req -H "Authorization: Bearer $TOKEN" "$@"; }
status_of() { printf '%s' "$1" | tail -n 1; }
body_of() { printf '%s' "$1" | sed '$d'; }
http_status_from_headers() { printf '%s' "$1" | awk '/^HTTP\// {c=$2} END {print c}'; }
lower_headers() { printf '%s' "$1" | tr 'A-Z' 'a-z' | tr -d '\r'; }
json_id() { printf '%s' "$1" | sed -n 's/.*"id":"\([^"]*\)".*/\1/p' | head -n 1; }
json_token() { printf '%s' "$1" | sed -n 's/.*"token":"\([^"]*\)".*/\1/p' | head -n 1; }
json_code() { printf '%s' "$1" | sed -n 's/.*"code":\([0-9]*\).*/\1/p' | head -n 1; }

printf 'DEPLOY VERIFY START base=%s\n' "$BASE_URL"

# ------------------------------------------------------------------------------
step '1/6 health GET /api/v1/health'
R=$(req "$BASE_URL/health") || fail 'health 请求失败，检查容器是否启动与端口是否可达'
S=$(status_of "$R")
B=$(body_of "$R")
[[ "$S" == "200" ]] || fail "health 期望 200，实际 $S，响应 $B"
CLEAN=$(printf '%s' "$B" | tr -d '[:space:]')
[[ "$CLEAN" == *'"status":"ok"'* ]] || fail "health 响应缺 status ok，实际 $B"
pass 'health 返回 200 且 status 为 ok'

# ------------------------------------------------------------------------------
step '2/6 pair POST /api/v1/auth/pair'
if [[ -n "$TOKEN" ]]; then
  skip '已注入 TOKEN，跳过配对'
else
  [[ -n "$PAIR_CODE" ]] || fail 'PAIR_CODE 未设置，请从 docker compose logs backup 读取一次性配对码后传入'
  R=$(req -X POST -H 'Content-Type: application/json' \
      -d "{\"pairCode\":\"$PAIR_CODE\",\"deviceName\":\"$DEVICE_NAME\"}" \
      "$BASE_URL/auth/pair") || fail 'pair 请求失败'
  S=$(status_of "$R")
  B=$(body_of "$R")
  [[ "$S" == "200" ]] || fail "pair 期望 200，实际 $S，响应 $B（40101 表示配对码错误、过期或已使用）"
  TOKEN=$(json_token "$B")
  [[ -n "$TOKEN" ]] || fail "pair 响应未取得 token，响应 $B"
  pass 'pair 返回 200 且取得 token'
fi

# ------------------------------------------------------------------------------
step '3/6 tus OPTIONS /api/v1/uploads'
H=$(curl "${CURL_OPTS[@]}" -D - -o /dev/null -X OPTIONS "$BASE_URL/uploads") || fail 'tus OPTIONS 请求失败'
SH=$(http_status_from_headers "$H")
LH=$(lower_headers "$H")
[[ "$SH" == "204" ]] || fail "tus OPTIONS 期望 204，实际 $SH"
[[ "$LH" == *'tus-resumable: 2.0.0'* ]] || fail 'tus OPTIONS 缺 Tus-Resumable 2.0.0'
[[ "$LH" == *'tus-version: 2.0.0'* ]] || fail 'tus OPTIONS 缺 Tus-Version 2.0.0'
[[ "$LH" == *'tus-max-size:'* ]] || fail 'tus OPTIONS 缺 Tus-Max-Size'
pass 'tus OPTIONS 返回 204 且带 tus 2.0 能力头'

# ------------------------------------------------------------------------------
step '4/6 Range 下载 GET /api/v1/resources/{resourceId}/content'
if [[ -z "$RANGE_RESOURCE_ID" ]]; then
  R=""
  R=$(auth_get "$BASE_URL/assets") || true
  S=$(status_of "$R")
  if [[ "$S" == "200" ]]; then
    B=$(body_of "$R")
    AID=$(json_id "$B")
    if [[ -n "$AID" ]]; then
      RR=""
      RR=$(auth_get "$BASE_URL/assets/$AID/resources") || true
      if [[ "$(status_of "$RR")" == "200" ]]; then
        BR=$(body_of "$RR")
        if [[ "$(printf '%s' "$BR" | tr -d '[:space:]')" == *'"status":"ready"'* ]]; then
          RANGE_RESOURCE_ID=$(json_id "$BR")
        fi
      fi
    fi
  fi
fi

if [[ -z "$RANGE_RESOURCE_ID" ]]; then
  skip '无 ready 资源，Range 206 未覆盖；首次备份后设 RANGE_RESOURCE_ID 复跑本脚本'
else
  H=$(curl "${CURL_OPTS[@]}" -D - -o /dev/null \
      -H "Authorization: Bearer $TOKEN" -H 'Range: bytes=0-1023' \
      "$BASE_URL/resources/$RANGE_RESOURCE_ID/content") || fail 'Range 下载请求失败'
  SR=$(http_status_from_headers "$H")
  LR=$(lower_headers "$H")
  [[ "$SR" == "206" ]] || fail "Range 期望 206，实际 $SR"
  [[ "$LR" == *'content-range: bytes '* ]] || fail 'Range 响应缺 Content-Range'
  [[ "$LR" == *'accept-ranges: bytes'* ]] || fail 'Range 响应缺 Accept-Ranges bytes'
  [[ "$LR" == *'etag: "'* ]] || fail 'Range 响应缺 ETag'
  pass "Range 返回 206 且带 Content-Range、Accept-Ranges、ETag（resourceId=$RANGE_RESOURCE_ID）"
fi

# ------------------------------------------------------------------------------
step '5/6 stats GET /api/v1/stats'
R=$(auth_get "$BASE_URL/stats") || fail 'stats 请求失败'
S=$(status_of "$R")
B=$(body_of "$R")
[[ "$S" == "200" ]] || fail "stats 期望 200，实际 $S，响应 $B"
[[ "$(json_code "$B")" == "0" ]] || fail "stats 期望 code 0，实际 $(json_code "$B")，响应 $B"
for FIELD in assetCount livePhotoCount readyCount partialCount failedCount sizeBytes; do
  [[ "$B" == *"\"$FIELD\""* ]] || fail "stats 缺字段 $FIELD"
done
pass 'stats 返回 200、code 0 且字段齐全'

# ------------------------------------------------------------------------------
step '6/6 未认证访问 GET /api/v1/assets 应 401'
S401=$(curl "${CURL_OPTS[@]}" -o /dev/null -w '%{http_code}' "$BASE_URL/assets") || fail '未认证请求失败'
[[ "$S401" == "401" ]] || fail "未认证 /assets 期望 401，实际 $S401"
pass '未认证访问被拒绝 401'

printf 'RESULT PASS PASS=%d SKIP=%d\n' "$PASS_COUNT" "$SKIP_COUNT"
if [[ "$SKIP_COUNT" -gt 0 ]]; then
  printf 'NOTE 存在 SKIP 项，按上方各自的 SKIP 原因补齐条件后复跑本脚本。\n'
fi
printf 'NOTE 本脚本只做 HTTP 层自检，不覆盖真机 Live Photo 长按验证、Tailscale 外网链路、备份恢复演练。\n'
