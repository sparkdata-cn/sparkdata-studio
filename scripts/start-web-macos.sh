#!/bin/sh
set -eu
umask 077
cd "$(dirname "$0")/.."
# Finder启动的终端也能找到常见安装位置中的Rust和Flutter。
PATH="$PATH:$HOME/.cargo/bin:/opt/homebrew/bin:/usr/local/bin:/usr/sbin"
export PATH
if [ "$(uname -s)" != Darwin ]; then
  printf '%s\n' '此脚本用于macOS；其他系统请运行 sh scripts/run.sh。' >&2
  exit 1
fi
port=${SPARKDATA_WEB_PORT:-8787}
case "$port" in ''|*[!0-9]*) printf '%s\n' '端口必须是1至65535之间的整数。' >&2; exit 1;; esac
if [ "${#port}" -gt 5 ] || [ "$port" -lt 1 ] || [ "$port" -gt 65535 ]; then
  printf '%s\n' '端口必须是1至65535之间的整数。' >&2
  exit 1
fi
url="http://127.0.0.1:$port"
ready(){
  curl --noproxy '*' --fail --silent --max-time 2 "$url/api/v1/status" 2>/dev/null |
    grep -Eq '"mode"[[:space:]]*:[[:space:]]*"local_research"' &&
    curl --noproxy '*' --fail --silent --max-time 2 "$url/" >/dev/null 2>&1
}
open_web(){
  printf 'Web已就绪：%s\n' "$url/"
  if ! open "$url/"; then printf '请在浏览器中手动打开：%s/\n' "$url"; fi
}
if ready; then
  printf '%s\n' '检测到已运行的SparkData，直接打开页面。'
  open_web
  exit 0
fi
if lsof -nP -iTCP:"$port" -sTCP:LISTEN >/dev/null 2>&1; then
  printf '端口%s已被占用或服务尚未就绪。请检查原启动终端，或设置SPARKDATA_WEB_PORT换端口。\n' "$port" >&2
  exit 1
fi
if ! command -v cargo >/dev/null 2>&1; then
  printf '%s\n' '未找到Rust/Cargo。请先安装Rust，再双击启动。' >&2
  exit 1
fi
printf '%s\n' '正在构建Web版，首次启动可能需要几分钟…'
sh scripts/build.sh
if [ -f scripts/setup-agent-memory.sh ]; then
  if ! sh scripts/setup-agent-memory.sh; then
    printf '%s\n' '本机记忆暂未准备好，继续启动行情和问答功能；稍后可重新启动再试。'
  fi
fi
server_pid=
cleanup(){
  if [ -n "$server_pid" ]; then
    kill -INT "$server_pid" 2>/dev/null || true
    wait "$server_pid" 2>/dev/null || true
  fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP
target/debug/sparkdata-studio serve --bind "127.0.0.1:$port" &
server_pid=$!
attempt=0
until ready; do
  if ! kill -0 "$server_pid" 2>/dev/null; then
    printf '%s\n' '启动未完成，请查看上方错误信息。' >&2
    exit 1
  fi
  attempt=$((attempt+1))
  if [ "$attempt" -ge 50 ]; then
    printf '%s\n' '等待服务超时，请查看上方错误信息。' >&2
    exit 1
  fi
  sleep 0.2
done
open_web
printf '%s\n' '请保持此终端打开；按Ctrl+C停止Web服务。'
wait "$server_pid"
server_pid=
