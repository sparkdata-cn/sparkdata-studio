#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
root=$(pwd)
. "$root/scripts/workspace-paths.sh"
workspace_init "$root" sparkdata-studio
mode=${1:-dev}
case "$mode" in dev|release) ;; *) echo 'Usage: build.sh [dev|release]' >&2; exit 2;; esac
(cd apps/flutter && sh ../../scripts/flutter.sh pub get && sh ../../scripts/flutter.sh build web --release --no-web-resources-cdn)
if [ "$mode" = release ]; then SPARKDATA_EMBED_WEB=1 cargo build --release --locked -p sparkdata-studio; else cargo build --locked -p sparkdata-studio; fi
if [ "$mode" = release ]; then
 version=$(sed -n 's/^version = "\([^"]*\)"/\1/p' Cargo.toml | head -n 1)
 workspace_release sparkdata-studio "$version"
 mkdir -p "$out/bin"
 cp target/release/sparkdata-studio "$out/bin/"
 rm -rf "$out/web"
 cp -R apps/flutter/build/web "$out/web"
 if [ -d "$root/target/flutter/apps/flutter/build/macos/Build/Products/Release/SparkData.app" ]; then
  mkdir -p "$out/macos"
  ditto "$root/target/flutter/apps/flutter/build/macos/Build/Products/Release/SparkData.app" "$out/macos/SparkData.app"
  codesign --verify --deep --strict "$out/macos/SparkData.app"
 fi
 (cd "$out" && shasum -a 256 bin/sparkdata-studio web/index.html > SHA256SUMS && shasum -a 256 -c SHA256SUMS)
 workspace_finish sparkdata-studio "$version"
 printf '发布目录：%s\n' "$out"
else
 printf '%s\n' 'Built Rust service and Flutter Web. Start with sh scripts/run.sh'
fi
