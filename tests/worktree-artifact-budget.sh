#!/bin/sh
# 用隔离 Git 仓库核对跨 worktree 总量、硬链接去重和无法完整测量时失败关闭。
set -eu
cd "$(dirname "$0")/.."
root=$PWD
run=$(mktemp -d "${TMPDIR:-/tmp}/sparkdata-budget.XXXXXX")
trap 'rm -rf "$run"' EXIT HUP INT TERM
repository="$run/repository"
extra="$run/extra worktree"
mkdir -p "$repository/scripts"
cp scripts/check-artifact-budget.py scripts/check-worktree-artifact-budget.py "$repository/scripts/"
git -C "$repository" init -q
git -C "$repository" add scripts
git -C "$repository" -c user.name=Fixture -c user.email=fixture@example.invalid commit -qm '预算检查夹具'
git -C "$repository" worktree add --detach -q "$extra"
mkdir -p "$repository/target" "$extra/target"
dd if=/dev/zero of="$repository/target/payload" bs=1024 count=8 2>/dev/null
ln "$repository/target/payload" "$extra/target/payload"
python3 "$repository/scripts/check-artifact-budget.py" --root "$repository" > "$run/main.txt"
python3 "$repository/scripts/check-artifact-budget.py" --root "$extra" > "$run/extra.txt"
python3 "$repository/scripts/check-worktree-artifact-budget.py" > "$run/aggregate.txt"
first=$(sed -n 's/^artifact_bytes=\([0-9]*\).*/\1/p' "$run/main.txt")
second=$(sed -n 's/^artifact_bytes=\([0-9]*\).*/\1/p' "$run/extra.txt")
total=$(sed -n 's/^worktree_artifact_bytes=\([0-9]*\).*/\1/p' "$run/aggregate.txt")
[ "$total" -lt "$((first + second))" ]
rg -q 'worktrees=2' "$run/aggregate.txt"
mv "$extra/target" "$run/parked-target"
ln -s "$run/parked-target" "$extra/target"
if python3 "$repository/scripts/check-worktree-artifact-budget.py" > "$run/rejected.txt" 2>&1; then exit 1; fi
rg -q 'worktree_artifact_budget_error' "$run/rejected.txt"
rm "$extra/target"
mv "$run/parked-target" "$extra/target"
mv "$extra" "$run/missing-worktree"
if python3 "$repository/scripts/check-worktree-artifact-budget.py" > "$run/missing.txt" 2>&1; then exit 1; fi
rg -q 'worktree_artifact_budget_error' "$run/missing.txt"
printf '%s\n' 'PASS: 跨 worktree 计量、路径空格、硬链接去重、根链接及缺失 worktree 失败关闭。'
