#!/bin/sh
set -eu
umask 077
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
. "$root/scripts/workspace-paths.sh"
workspace_init "$root" sparkdata-studio
workspace_flutter "$root/apps/flutter"
flutter=${FLUTTER_BIN:-}
if [ -z "$flutter" ] && [ -x "${SPARKDATA_STUDIO_HOME:-$HOME/.sparkdata-studio}/toolchains/flutter/bin/flutter" ]; then
 flutter="${SPARKDATA_STUDIO_HOME:-$HOME/.sparkdata-studio}/toolchains/flutter/bin/flutter"
fi
if [ -z "$flutter" ]; then flutter=$(command -v flutter || true); fi
[ -n "$flutter" ] || { echo '请安装 Flutter 或设置 FLUTTER_BIN。' >&2; exit 127; }
# 每个工程使用独立的 Flutter 配置目录，避免路径缓存冲突。
XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-${SPARKDATA_STUDIO_HOME:-$HOME/.sparkdata-studio}/config/flutter/apps-flutter}"
mkdir -p "$XDG_CONFIG_HOME"
chmod 700 "$XDG_CONFIG_HOME"
GRADLE_USER_HOME="$root/target/gradle"
export XDG_CONFIG_HOME GRADLE_USER_HOME CI=true FLUTTER_SUPPRESS_ANALYTICS=true
exec "$flutter" "$@"
