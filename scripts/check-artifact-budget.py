#!/usr/bin/env python3
"""检查仓库生成物体积，不读取文件内容，也不自动删除文件。"""
import argparse
import os
from pathlib import Path
import stat
import sys

LIMIT_BYTES = 10_000_000_000
GENERATED_DIRS = {
    "target", "release", "build", "dist", "node_modules", "Pods", "coverage",
    ".local", ".cache", ".dart_tool", ".gradle", ".cxx", ".next", ".astro",
    ".nuxt", ".svelte-kit", ".turbo", ".vite", ".parcel-cache",
    ".pytest_cache", "__pycache__",
}


def artifact_bytes(root, seen=None):
    total = 0
    # 多 worktree 统计可共享身份集合，避免硬链接和重叠目录重复计数。
    if seen is None:
        seen = set()
    pending = [(root, False)]
    while pending:
        path, generated = pending.pop()
        metadata = path.lstat()
        if generated:
            identity = (metadata.st_dev, metadata.st_ino)
            if metadata.st_ino and identity in seen:
                continue
            seen.add(identity)
            total += max(metadata.st_size, getattr(metadata, "st_blocks", 0) * 512)
        if stat.S_ISDIR(metadata.st_mode):
            with os.scandir(path) as entries:
                for entry in entries:
                    if entry.name == ".git" and not generated:
                        continue
                    selected = generated or entry.name in GENERATED_DIRS
                    if selected or entry.is_dir(follow_symlinks=False):
                        pending.append((Path(entry.path), selected))
    return total


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parent.parent)
    parser.add_argument("--limit-bytes", type=int, default=LIMIT_BYTES,
                        help="仅可收紧上限，用于小体积回归；不能超过10GB")
    args = parser.parse_args()
    if not 0 < args.limit_bytes <= LIMIT_BYTES:
        parser.error("limit must be between 1 and 10000000000 bytes")
    root = args.root.resolve(strict=True)
    if not root.is_dir():
        parser.error("repository directory required")
    for name in ("target", "release"):
        if (root / name).is_symlink():
            print("artifact_budget_error: generated root must not be a symlink", file=sys.stderr)
            return 2
    try:
        used = artifact_bytes(root)
    except OSError:
        print("artifact_budget_error: unable to measure all generated paths", file=sys.stderr)
        return 2
    print(f"artifact_bytes={used} limit_bytes={args.limit_bytes}")
    if used > args.limit_bytes:
        print("artifact_budget_exceeded: stop builds; remove only verified inactive generated files",
              file=sys.stderr)
        return 1
    if used * 5 >= args.limit_bytes * 4:
        print("artifact_budget_warning: at least 80 percent used; reclaim space before more work",
              file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
