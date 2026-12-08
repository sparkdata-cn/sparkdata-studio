#!/bin/sh
# 仅以小体积合成文件验证预算边界，不分配大文件或读取真实私人数据。
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
fixture="$tmp/project with spaces"
checker="$root/scripts/check-artifact-budget.py"
mkdir -p "$fixture/target" "$fixture/release/demo/1" "$fixture/website/node_modules" "$fixture/.git" "$fixture/app"
dd if=/dev/zero of="$fixture/target/binary" bs=1024 count=64 2>/dev/null
dd if=/dev/zero of="$fixture/release/demo/1/package" bs=1024 count=4 2>/dev/null
bytes() {
 python3 "$checker" --root "$fixture" --limit-bytes 262144 | awk '{split($1,a,"="); print a[2]; exit}'
}
used=$(bytes)
dd if=/dev/zero of="$fixture/source.rs" bs=1024 count=512 2>/dev/null
dd if=/dev/zero of="$fixture/.git/history" bs=1024 count=512 2>/dev/null
test "$(bytes)" = "$used"
python3 "$checker" --root "$fixture" --limit-bytes "$used" > "$tmp/at-limit" 2> "$tmp/warning"
grep -q artifact_budget_warning "$tmp/warning"
if python3 "$checker" --root "$fixture" --limit-bytes "$((used - 1))" > "$tmp/over-limit" 2> "$tmp/error"; then
 echo 'over-budget tree accepted' >&2; exit 1
fi
grep -q artifact_budget_exceeded "$tmp/error"
test -f "$fixture/target/binary"
test -f "$fixture/release/demo/1/package"
ln "$fixture/target/binary" "$fixture/release/demo/1/hardlink"
ln -s "$fixture/target" "$fixture/app/.dart_tool"
linked=$(bytes)
test "$((linked - used))" -lt 65536
dd if=/dev/zero of="$fixture/website/node_modules/cache" bs=1024 count=512 2>/dev/null
if python3 "$checker" --root "$fixture" --limit-bytes 262144 > "$tmp/cache-report" 2> "$tmp/cache-error"; then
 echo 'dependency artifacts omitted from total' >&2; exit 1
fi
test -f "$fixture/website/node_modules/cache"
rm "$fixture/website/node_modules/cache"
python3 "$checker" --root "$fixture" > "$tmp/default-report"
grep -q 'limit_bytes=10000000000' "$tmp/default-report"
for limit in 0 10000000001; do
 if python3 "$checker" --root "$fixture" --limit-bytes "$limit" > "$tmp/invalid-report" 2> "$tmp/invalid-error"; then
  echo 'invalid or raised budget accepted' >&2; exit 1
 fi
done
mv "$fixture/target" "$tmp/external-target"
ln -s "$tmp/external-target" "$fixture/target"
if python3 "$checker" --root "$fixture" > "$tmp/link-report" 2> "$tmp/link-error"; then
 echo 'redirected generated root accepted' >&2; exit 1
fi
test -f "$tmp/external-target/binary"
printf '%s\n' 'PASS: 10GB ceiling, exact boundary, combined artifacts, no deletion, source exclusions, aliases and hardlinks.'

sh tests/worktree-artifact-budget.sh
