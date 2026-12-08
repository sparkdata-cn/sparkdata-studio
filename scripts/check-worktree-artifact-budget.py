#!/usr/bin/env python3
"""统计本仓库全部 worktree 的生成物，不读取内容或自动删除。"""
import importlib.util
from pathlib import Path
import subprocess
import sys

sys.dont_write_bytecode = True
root = Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location('budget', root / 'scripts/check-artifact-budget.py')
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
try:
    listing = subprocess.check_output(
        ['git', 'worktree', 'list', '--porcelain', '-z'], cwd=root, text=True,
        stderr=subprocess.DEVNULL,
    )
    roots = [Path(field[len('worktree '):]) for field in listing.split('\0')
             if field.startswith('worktree ')]
    if not roots or any(not path.is_dir() for path in roots):
        raise OSError('worktree unavailable')
    for path in roots:
        if any((path / name).is_symlink() for name in ('target', 'release')):
            raise OSError('generated root must not be a symlink')
    seen = set()
    used = sum(module.artifact_bytes(path, seen) for path in roots)
except (OSError, subprocess.CalledProcessError):
    raise SystemExit('worktree_artifact_budget_error: unable to measure every worktree')
print(f'worktree_artifact_bytes={used} limit_bytes={module.LIMIT_BYTES} worktrees={len(roots)}')
if used > module.LIMIT_BYTES:
    raise SystemExit('worktree_artifact_budget_exceeded')
if used >= 8_000_000_000:
    print('worktree_artifact_budget_warning')
