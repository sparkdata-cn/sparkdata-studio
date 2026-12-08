#!/bin/sh
set -eu
here=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
root=$(CDPATH= cd -- "$here/../.." && pwd)
mode=${1:-desktop}
case "$mode" in desktop|web|check) ;; *) printf '%s\n' '用法：start.sh [desktop|web|check]' >&2; exit 2;; esac
release=
for marker in $(cd "$root/release/sparkdata-studio" && ls -1t */.complete); do
 candidate="$root/release/sparkdata-studio/${marker%/.complete}"
 if [ -x "$candidate/bin/sparkdata-studio" ] && [ -d "$candidate/macos/SparkData.app" ] && [ -f "$candidate/web/index.html" ]; then release=$candidate; break; fi
done
[ -n "$release" ] || { printf '%s\n' '没有完整的macOS发布，请重新构建。' >&2; exit 1; }
binary="$release/bin/sparkdata-studio"
web="$release/web"
if [ "$mode" = check ];then "$binary" --version;exit 0;fi
cd "$root"
ready(){
 curl --noproxy '*' -fsS --max-time 2 http://127.0.0.1:8787/api/v1/status 2>/dev/null |
 grep -Eq '"mode"[[:space:]]*:[[:space:]]*"local_research"'
}
show_app(){
 if [ "$mode" = web ];then open http://127.0.0.1:8787/;else open "$release/macos/SparkData.app";fi
}
if ready;then
 printf '%s\n' '复用已运行的本机服务。若版本不同，请在原启动窗口停止后重新打开。'
 show_app
 exit 0
fi
if lsof -nP -iTCP:8787 -sTCP:LISTEN >/dev/null 2>&1;then
 printf '%s\n' '8787端口被其他程序占用，请检查后再启动。' >&2;exit 1
fi
if [ "$(uname -m)" != arm64 ];then
 printf '%s\n' '随附服务程序适用于Apple Silicon；Intel Mac需另行构建Rust服务。' >&2;exit 1
fi
export APP_WEB_ROOT="$web"
server_pid=
cleanup(){ if [ -n "$server_pid" ];then kill -INT "$server_pid" 2>/dev/null||true;wait "$server_pid" 2>/dev/null||true;fi; }
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP
"$binary" serve --bind 127.0.0.1:8787 &
server_pid=$!
attempt=0
until ready;do
 kill -0 "$server_pid" 2>/dev/null || { printf '%s\n' '服务启动失败，请查看上方提示。' >&2;exit 1; }
 attempt=$((attempt+1));[ "$attempt" -lt 60 ]||{ printf '%s\n' '等待服务超时。' >&2;exit 1; }
 sleep .25
done
show_app
printf '%s\n' '请保持本窗口打开；按Ctrl+C停止本次启动的服务。'
wait "$server_pid"
