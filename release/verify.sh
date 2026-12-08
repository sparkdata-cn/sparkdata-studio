#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$root"
for script in release/macos/*.sh release/macos/*.command;do sh -n "$script";done
sh release/macos/start.sh check
for app in release/sparkdata-studio/*/macos/SparkData.app; do
 [ ! -d "$app" ] || codesign --verify --deep --strict "$app"
done
# 验证带空格路径、复用服务与端口冲突；不打开窗口、不启动或停止真实服务。
mkdir -p "$root/target/tests"
tmp=$(mktemp -d "$root/target/tests/release-verify.XXXXXX")
trap 'rm -r "$tmp"' EXIT HUP INT TERM
project="$tmp/project with spaces"
mkdir -p "$project/release/sparkdata-studio/1/bin" "$project/release/sparkdata-studio/1/macos/SparkData.app" "$project/release/sparkdata-studio/1/web" "$tmp/bin" "$project/release/macos"
touch "$project/release/sparkdata-studio/1/.complete"
printf 'test\n' > "$project/Cargo.toml"
printf '<html></html>\n' > "$project/release/sparkdata-studio/1/web/index.html"
cp release/macos/start.sh "$project/release/macos/start.sh"
cat > "$project/release/sparkdata-studio/1/bin/sparkdata-studio" <<'MOCK'
#!/bin/sh
printf 'backend started\n' >> "$RELEASE_TEST_CALLS"
MOCK
cat > "$tmp/bin/curl" <<'MOCK'
#!/bin/sh
[ "${RELEASE_TEST_BUSY:-0}" = 0 ]||exit 7
printf '{"mode":"local_research"}\n'
MOCK
cat > "$tmp/bin/open" <<'MOCK'
#!/bin/sh
printf '%s\n' "$1" > "$RELEASE_TEST_OPEN"
MOCK
cat > "$tmp/bin/lsof" <<'MOCK'
#!/bin/sh
exit 0
MOCK
chmod +x "$tmp/bin/"* "$project/release/sparkdata-studio/1/bin/sparkdata-studio"
export RELEASE_TEST_CALLS="$tmp/calls" RELEASE_TEST_OPEN="$tmp/open"
PATH="$tmp/bin:$PATH" sh "$project/release/macos/start.sh" desktop >/dev/null
test "$(cat "$tmp/open")" = "$project/release/sparkdata-studio/1/macos/SparkData.app"
test ! -e "$tmp/calls"
PATH="$tmp/bin:$PATH" sh "$project/release/macos/start.sh" web >/dev/null
test "$(cat "$tmp/open")" = http://127.0.0.1:8787/
if RELEASE_TEST_BUSY=1 PATH="$tmp/bin:$PATH" sh "$project/release/macos/start.sh" web >/dev/null 2>&1;then exit 1;fi
test ! -e "$tmp/calls"
# 只检查实际分发文件，不扫描或打包构建缓存。
if find release/sparkdata-studio -type f \( -name '.env.local' -o -name 'settings.json' -o -name 'webhook-private.json' -o -name '*.sqlite3' -o -name '*api-key*' -o -name '*.jks' -o -name '*.keystore' \) | grep -q .;then
 printf '%s\n' '发布目录出现不应打包的私人文件。' >&2;exit 1
fi
printf '%s\n' 'PASS: shell syntax, copied macOS bundle, launcher reuse/path spaces/port conflict, and private-file exclusion.'
