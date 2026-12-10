#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
if [ ! -x target/debug/sparkdata-studio ]; then
  cargo build --locked --quiet -p sparkdata-studio
fi
root=$(pwd)
tmp=$(mktemp -d)
server_pid=
cleanup() {
  if [ -n "$server_pid" ]; then
    kill "$server_pid" 2>/dev/null || true
    wait "$server_pid" 2>/dev/null || true
  fi
  rm -rf "$tmp"
}
trap cleanup EXIT HUP INT TERM

mkdir -p "$tmp/web"
printf '%s\n' '<!doctype html><html><head><title>Studio Test</title></head><body>ok</body></html>' >"$tmp/web/index.html"

APP_DATA_DIR="$tmp/data" APP_WEB_ROOT="$tmp/web" SPARKDATA_NO_BROWSER=1 \
  SPARKDATA_API_KEY_FILE="$tmp/no-market-key" LLM_API_KEY_FILE="$tmp/no-model-key" \
  "$root/target/debug/sparkdata-studio" serve --bind 127.0.0.1:18787 --no-browser >"$tmp/server.log" 2>&1 &
server_pid=$!
base=http://127.0.0.1:18787
attempt=0
until curl --noproxy '*' --silent "$base/api/v1/status" >"$tmp/status"; do
  attempt=$((attempt+1))
  if [ "$attempt" -ge 50 ]; then cat "$tmp/server.log"; exit 1; fi
  sleep 0.1
done

jq -e '.app_name=="SparkData Studio" and .market.configured==false and .trading_enabled==false' "$tmp/status" >/dev/null
request() { curl --noproxy '*' --silent --show-error --max-time 10 --output "$tmp/response" --write-out '%{http_code}' "$@"; }

# 1. Host / Origin / Sec-Fetch-Site 跨站拦截
test "$(request -H 'Host: evil.example' "$base/api/v1/status")" = 403
test "$(request -H 'Origin: https://evil.example' "$base/api/v1/status")" = 403
test "$(request -H 'Sec-Fetch-Site: cross-site' "$base/api/v1/status")" = 403

# 2. X-Studio-Session 本机旁路进程拦截（未带会话令牌必须 401）
test "$(request "$base/api/v2/bootstrap")" = 401
test "$(request "$base/api/v1/settings")" = 401
test "$(request -X POST -H 'Content-Type: application/json' -d '{"confirm":true}' "$base/api/v2/system/shutdown")" = 401

# 3. 从首页 HTML 提取注入的本进程会话令牌并通过受保护 API 核验
curl --noproxy '*' --silent "$base/" >"$tmp/index.html"
tok=$(sed -n 's/.*window\.__STUDIO_SESSION_TOKEN__="\([a-f0-9]*\)".*/\1/p' "$tmp/index.html" | head -1)
test "${#tok}" -eq 64

test "$(request -H "X-Studio-Session: $tok" "$base/api/v1/settings")" = 200
jq -e '.secret_storage_mode != null and .market_key_configured == false' "$tmp/response" >/dev/null

test "$(request -H "X-Studio-Session: $tok" "$base/api/v2/bootstrap")" = 200
jq -e '.strategies != null and .data_hub != null and .settings != null' "$tmp/response" >/dev/null

printf '%s\n' 'PASS: loopback CSRF boundary, X-Studio-Session 401/200 enforcement, and Studio v2 bootstrap.'
