#!/usr/bin/env python3
"""SparkData Studio 开源仓库通用安全与零凭据防泄露门禁（CI 一票否决）。

扫描全仓可提交文件，阻断以下 5 类安全隐患：
1. 疑似真实 API Key、访问令牌或私钥文件；
2. 非回环公网 IPv4 地址（排除版本与文档保留网段）；
3. Cargo 仓外上级相对路径依赖（`../../`）；
4. 本机开发者绝对路径（如 macOS/Windows 用户目录与挂载盘绝对路径）；
5. 个人公开邮箱或外部私人对话分享链接。
"""

from __future__ import annotations

import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent

SKIP_DIRS = {
    ".git",
    "target",
    "build",
    "dist",
    ".dart_tool",
    "node_modules",
    "__pycache__",
    "ephemeral",
}

SKIP_SUFFIXES = {
    ".png",
    ".jpg",
    ".jpeg",
    ".gif",
    ".ico",
    ".webp",
    ".ttf",
    ".otf",
    ".woff",
    ".woff2",
    ".pdf",
    ".zip",
    ".gz",
    ".tar",
    ".lock",
    ".wasm",
}

# 豁免自身正则定义文件与 Flutter 本地构建生成的非跟踪临时文件
SELF_REL = pathlib.Path("scripts/check-sanitization.py")
WIRE_ADAPTER_REL = pathlib.Path("crates/app/src/sparkdata_v1_wire.rs")
SKIP_REL_FILES = {
    pathlib.Path("apps/flutter/ios/Flutter/Generated.xcconfig"),
    pathlib.Path("apps/flutter/ios/Flutter/flutter_export_environment.sh"),
    pathlib.Path("apps/flutter/.flutter-plugins-dependencies"),
}

# 允许的回环/文档占位 IP
ALLOWED_IPS = {"127.0.0.1", "0.0.0.0", "255.255.255.255"}

RULES: list[tuple[str, re.Pattern[str]]] = [
    (
        "developer_local_path",
        re.compile(
            r"/Users/[A-Za-z0-9._-]+|/home/[A-Za-z0-9._-]+/|C:\\Users\\[A-Za-z0-9._-]+|/mnt/[a-z]/[A-Za-z0-9._-]+",
            re.IGNORECASE,
        ),
    ),
    (
        "personal_email_or_share_link",
        re.compile(
            r"chatgpt\.com/s/|@(?:gmail|qq|163|126|foxmail)\.com",
            re.IGNORECASE,
        ),
    ),
        (
        "potential_real_secret",
        re.compile(
            r"sk-[A-Za-z0-9_-]{20,}|spk_[A-Za-z0-9_-]{24,}|adm_[A-Za-z0-9_-]{24,}|"
            r"ghp_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|"
            r"LTAI[A-Za-z0-9]{12,}|AKIA[0-9A-Z]{16}|"
            r"-----BEGIN [A-Z ]*PRIVATE KEY-----"
        ),
    ),
]

RAW_WIRE_VOCAB_RE = re.compile(
    r"\b(stockObject|indexObject|finStatementSubject|fundObject|"
    r"conceptObject|industryObject|limitUp|dragonTiger|marginObject|holderObject|"
    r"forecastObject|dividendObject|repurchaseObject|pledgeObject|blockTrade|"
    r"stk_limit|daily_basic|fina_indicator)\b",
    re.IGNORECASE,
)

IPV4_RE = re.compile(r"(?<![0-9.])(\d{1,3}(?:\.\d{1,3}){3})(?![0-9.])")
CARGO_PARENT_PATH_RE = re.compile(r'path\s*=\s*"\.\./\.\./')


def is_public_ipv4(ip: str) -> bool:
    if ip in ALLOWED_IPS:
        return False
    parts = ip.split(".")
    if len(parts) != 4:
        return False
    try:
        nums = [int(p) for p in parts]
    except ValueError:
        return False
    if any(n < 0 or n > 255 for n in nums):
        return False
    # 排除 0.x / 127.x 及 RFC 5737 文档保留段
    if nums[0] in (0, 127):
        return False
    if (nums[0], nums[1], nums[2]) in {(192, 0, 2), (198, 51, 100), (203, 0, 113)}:
        return False
    return True


def scan_file(path: pathlib.Path, rel: pathlib.Path) -> list[str]:
    findings: list[str] = []
    text = path.read_text(encoding="utf-8", errors="ignore")
    lines = text.splitlines()

    if path.name == "Cargo.toml":
        for idx, line in enumerate(lines, 1):
            if CARGO_PARENT_PATH_RE.search(line):
                findings.append(f"{rel}:{idx} [cargo_external_path_dep]")

    for idx, line in enumerate(lines, 1):
        # 放行社区导出脚本自身的脱敏正则字面量
        if rel == pathlib.Path("scripts/export-community-index.py") and "/Users/[A-Za-z0-9._-]+" in line:
            continue
        for rule_name, pattern in RULES:
            if pattern.search(line):
                findings.append(f"{rel}:{idx} [{rule_name}]")

        if rel != WIRE_ADAPTER_REL and RAW_WIRE_VOCAB_RE.search(line):
            findings.append(f"{rel}:{idx} [raw_wire_parameter_vocab]")

        for ip_match in IPV4_RE.finditer(line):
            ip = ip_match.group(1)
            if is_public_ipv4(ip) and not re.search(r"version|oid|xmlns|flutter|dart|sdk", line, re.IGNORECASE):
                findings.append(f"{rel}:{idx} [public_ipv4]")

    return findings


def main() -> int:
    violations: list[str] = []
    scanned = 0
    for path in sorted(ROOT.rglob("*")):
        if not path.is_file():
            continue
        rel = path.relative_to(ROOT)
        if rel == SELF_REL or rel in SKIP_REL_FILES:
            continue
        if any(part in SKIP_DIRS for part in rel.parts):
            continue
        if path.suffix.lower() in SKIP_SUFFIXES:
            continue
        scanned += 1
        violations.extend(scan_file(path, rel))

    # 额外对 dist/ 预编译单二进制制品（若存在）执行字节级本机路径与镜像指纹零泄露扫描
    dist_dir = ROOT / "dist"
    bin_leak_re = re.compile(
        r"/home/[A-Za-z0-9._-]+/|/Users/[A-Za-z0-9._-]+/|C:\\Users\\[A-Za-z0-9._-]+|/mnt/[a-z]/[A-Za-z0-9._-]+|rsproxy\.cn",
        re.IGNORECASE,
    )
    if dist_dir.is_dir():
        for bin_path in sorted(dist_dir.rglob("sparkdata-studio*")):
            if not bin_path.is_file() or bin_path.suffix.lower() in {".txt", ".md", ".zip", ".gz", ".bak"}:
                continue
            raw_latin1 = bin_path.read_bytes().decode("latin1")
            m = bin_leak_re.search(raw_latin1)
            if m:
                rel_bin = bin_path.relative_to(ROOT)
                violations.append(f"{rel_bin} [binary_local_path_leak:{m.group(0)}]")

    if violations:
        print(f"SANITIZATION FAILED: {len(violations)} violation(s) found across {scanned} files:", file=sys.stderr)
        for item in violations[:100]:
            print(f"  - {item}", file=sys.stderr)
        if len(violations) > 100:
            print(f"  ... and {len(violations) - 100} more", file=sys.stderr)
        return 1

    print(f"SANITIZATION PASSED: 0 violations across {scanned} files.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
