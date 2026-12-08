#!/bin/sh
# SparkData Studio 本地一键构建与启动脚本（Linux / macOS / WSL）
set -eu

ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$ROOT"

BIND="${SPARKDATA_BIND:-127.0.0.1:8787}"
WEB_DIR="${SPARKDATA_WEB_DIR:-$ROOT/apps/flutter/build/web}"

if [ ! -f "$WEB_DIR/index.html" ]; then
  if command -v flutter >/dev/null 2>&1; then
    echo ">>> 正在构建 Flutter Web 前端..."
    (cd "$ROOT/apps/flutter" && flutter pub get && flutter build web --release --no-web-resources-cdn)
  else
    echo "提示：未找到 flutter 命令且尚未生成 $WEB_DIR/index.html，将仅启动后端 API。" >&2
  fi
fi

echo ">>> 正在构建并启动 SparkData Studio (http://$BIND/)..."
export APP_WEB_ROOT="$WEB_DIR"
exec cargo run --bin sparkdata-studio -- serve --bind "$BIND"
