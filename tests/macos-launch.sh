#!/bin/sh
# 使用真实Rust服务、隔离数据目录和浏览器替身验证启动，不请求行情或模型。
set -eu
umask 077
cd "$(dirname "$0")/.."
if [ "$(uname -s)" != Darwin ]; then
  printf '%s\n' 'SKIP: macOS启动脚本仅在macOS验收。'
  exit 2
fi
cargo build --offline --locked --quiet -p sparkdata-studio
root=$(pwd)
tmp=$(mktemp -d)
launcher_pid=
stop_launcher(){
  if [ -n "$launcher_pid" ]; then
    kill -TERM "$launcher_pid" 2>/dev/null || true
    wait "$launcher_pid" 2>/dev/null || true
    launcher_pid=
  fi
}
cleanup(){ stop_launcher; rm -rf "$tmp"; }
trap cleanup EXIT HUP INT TERM
project="$tmp/project with spaces"
mkdir -p "$project/scripts" "$tmp/bin"
cp start-web.command "$project/"
cp scripts/start-web-macos.sh "$project/scripts/"
cat >"$project/scripts/build.sh" <<'SH'
set -eu
printf 'build\n' >>"$LAUNCH_TEST_BUILD_LOG"
if [ "${LAUNCH_TEST_BUILD_FAIL:-0}" = 1 ]; then exit 23; fi
mkdir -p apps/flutter/build/web target/debug
printf 'SparkData启动验收\n' >apps/flutter/build/web/index.html
ln -sf "$LAUNCH_TEST_BINARY" target/debug/sparkdata-studio
SH
cat >"$tmp/bin/open" <<'SH'
#!/bin/sh
printf '%s\n' "$1" >>"$LAUNCH_TEST_OPEN_LOG"
SH
cat >"$tmp/bin/curl" <<'SH'
#!/bin/sh
if [ "${LAUNCH_TEST_CONFLICT:-0}" = 1 ]; then exit 22; fi
exec "$LAUNCH_TEST_REAL_CURL" "$@"
SH
chmod +x "$tmp/bin/open" "$tmp/bin/curl"
export LAUNCH_TEST_BINARY="$root/target/debug/sparkdata-studio"
export LAUNCH_TEST_BUILD_LOG="$tmp/build.log" LAUNCH_TEST_OPEN_LOG="$tmp/open.log"
export LAUNCH_TEST_REAL_CURL="$(command -v curl)"
export SPARKDATA_WEB_PORT=${MAC_LAUNCH_TEST_PORT:-18940}
export APP_DATA_DIR="$tmp/data" SPARKDATA_API_KEY_FILE="$tmp/no-market" LLM_API_KEY_FILE="$tmp/no-model"
if lsof -nP -iTCP:"$SPARKDATA_WEB_PORT" -sTCP:LISTEN >/dev/null 2>&1; then
  printf '%s\n' 'FAIL: 验收端口被占用，可设置MAC_LAUNCH_TEST_PORT。' >&2; exit 1
fi
PATH="$tmp/bin:$PATH"
export PATH
base="http://127.0.0.1:$SPARKDATA_WEB_PORT"
(cd / && exec "$project/start-web.command") >"$tmp/start.log" 2>&1 &
launcher_pid=$!
attempt=0
until [ -s "$LAUNCH_TEST_OPEN_LOG" ]; do
  if ! kill -0 "$launcher_pid" 2>/dev/null; then cat "$tmp/start.log"; exit 1; fi
  attempt=$((attempt+1)); test "$attempt" -lt 150; sleep 0.1
done
test "$(cat "$LAUNCH_TEST_OPEN_LOG")" = "$base/"
curl --noproxy '*' --fail --silent "$base/api/v1/status" >"$tmp/status.json"
jq -e '.mode=="local_research" and .market.configured==false and .model.configured==false' "$tmp/status.json" >/dev/null
(cd / && "$project/start-web.command") >"$tmp/reuse.log" 2>&1
test "$(wc -l <"$LAUNCH_TEST_BUILD_LOG" | tr -d ' ')" = 1
test "$(wc -l <"$LAUNCH_TEST_OPEN_LOG" | tr -d ' ')" = 2
if LAUNCH_TEST_CONFLICT=1 "$project/start-web.command" >"$tmp/conflict.log" 2>&1; then exit 1; fi
grep -q '端口.*已被占用' "$tmp/conflict.log"
curl --noproxy '*' --fail --silent "$base/api/v1/status" >/dev/null
stop_launcher
if curl --noproxy '*' --fail --silent --max-time 2 "$base/api/v1/status" >/dev/null 2>&1; then exit 1; fi
if LAUNCH_TEST_BUILD_FAIL=1 "$project/start-web.command" >"$tmp/build-failure.log" 2>&1; then exit 1; fi
if LAUNCH_TEST_BINARY=/usr/bin/false "$project/start-web.command" >"$tmp/start-failure.log" 2>&1; then exit 1; fi
grep -q '启动未完成' "$tmp/start-failure.log"
if SPARKDATA_WEB_PORT=invalid "$project/start-web.command" >"$tmp/invalid-port.log" 2>&1; then exit 1; fi
grep -q '端口必须' "$tmp/invalid-port.log"
test "$(wc -l <"$LAUNCH_TEST_OPEN_LOG" | tr -d ' ')" = 2
printf '%s\n' 'PASS: macOS启动、带空格路径、就绪后打开、重复复用、端口冲突、停止清理、构建/启动失败和端口校验；浏览器使用替身。'
