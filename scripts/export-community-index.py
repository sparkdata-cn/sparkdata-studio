#!/usr/bin/env python3
"""将本地脱敏后的 .sdcard.json 策略卡批量校验并汇总为社区卡牌库标准 index.json。

职责边界：
- 仅用于开源策略代码与参数配方的静态索引装配（Apache-2.0 / MIT 开源协议）；
- 严禁包含任何 API Key、本机路径、收益排行榜、收费标签或实盘信号字段；
- 对每张策略源码自动执行 Python AST 静态安全校验（与 Rust 沙箱白名单一致）。
"""

from __future__ import annotations

import ast
import datetime
import json
import pathlib
import re
import sys

ALLOWED_IMPORTS = {
    "math",
    "cmath",
    "statistics",
    "decimal",
    "fractions",
    "datetime",
    "collections",
    "itertools",
    "functools",
}
COMPLIANCE_FORBIDDEN_RE = re.compile(
    r"稳赚|必涨|保证收益|保本|推荐买入|买入评级|卖出评级|目标价|港股|美股|纳斯达克|标普|收费购买|收益排行|代客理财",
    re.IGNORECASE,
)
SECRET_OR_PATH_RE = re.compile(
    r"sk-[A-Za-z0-9_-]{16,}|spk_[A-Za-z0-9_-]{16,}|ghp_[A-Za-z0-9]{16,}|"
    r"github_pat_[A-Za-z0-9_]{16,}|[A-Za-z]:\\Users\\|/Users/[A-Za-z0-9._-]+|/mnt/[a-z]/",
    re.IGNORECASE,
)
FORBIDDEN_CALLS = {
    "eval",
    "exec",
    "compile",
    "open",
    "__import__",
    "getattr",
    "setattr",
    "delattr",
    "globals",
    "locals",
    "vars",
    "type",
    "input",
    "breakpoint",
    "dir",
    "help",
    "memoryview",
    "object",
    "super",
    "classmethod",
    "staticmethod",
    "property",
}
FORBIDDEN_BROKER_NAMES = {
    "passorder",
    "order",
    "order_target",
    "order_value",
    "order_target_value",
    "order_target_percent",
    "cancel_order",
    "xttrader",
    "get_trade_detail_data",
    "ContextInfo",
}
FORBIDDEN_ATTRS = {
    "builtins",
    "bltns",
    "sys",
    "os",
    "modules",
    "codecs",
    "importlib",
    "loader",
    "spec",
    "gi_frame",
    "gi_code",
    "cr_frame",
    "cr_code",
    "f_globals",
    "f_locals",
    "f_builtins",
    "tb_frame",
    "attrgetter",
    "methodcaller",
    "itemgetter",
    "format",
    "format_map",
    "mro",
    "subclasses",
}
ALLOWED_MODULES = {
    "basic",
    "financial",
    "index_sector",
    "capital",
    "valuation",
    "fund",
    "research",
    "intraday",
}


def ast_audit(code: str) -> list[str]:
    violations: list[str] = []
    try:
        tree = ast.parse(code)
    except SyntaxError as exc:
        return [f"Python syntax error: {exc.msg} (line {exc.lineno})"]

    has_entry = False
    match_nodes = tuple(
        t for t in (getattr(ast, "Match", None), getattr(ast, "MatchClass", None)) if t is not None
    )
    for node in ast.walk(tree):
        if match_nodes and isinstance(node, match_nodes):
            violations.append("forbidden structural pattern matching: match/MatchClass")
        elif isinstance(node, ast.FunctionDef) and node.name in {
            "generate_signals",
            "generate_weights",
        }:
            has_entry = True
        elif isinstance(node, ast.Import):
            for alias in node.names:
                if "." in alias.name or alias.name not in ALLOWED_IMPORTS:
                    violations.append(f"disallowed import: {alias.name}")
        elif isinstance(node, ast.ImportFrom):
            mod = node.module or ""
            if node.level != 0 or "." in mod or mod not in ALLOWED_IMPORTS:
                violations.append(f"disallowed from-import: {node.module}")
            for alias in node.names:
                if alias.name == "*" or alias.name.startswith("_") or alias.name in FORBIDDEN_ATTRS:
                    violations.append(f"disallowed symbol import: {mod}.{alias.name}")
        elif isinstance(node, ast.Name) and (
            (node.id.startswith("__") and node.id != "__name__")
            or node.id in FORBIDDEN_CALLS
            or node.id in FORBIDDEN_BROKER_NAMES
        ):
            violations.append(f"forbidden identifier: {node.id}")
        elif (
            isinstance(node, ast.AugAssign)
            and isinstance(node.op, (ast.Pow, ast.Mult, ast.LShift))
            and not isinstance(node.target, ast.Name)
        ):
            violations.append("forbidden subscript augmented assignment (*=, **=, <<=)")
        elif isinstance(node, ast.Call) and isinstance(node.func, ast.Name):
            if node.func.id in FORBIDDEN_CALLS:
                violations.append(f"forbidden call: {node.func.id}")
        elif isinstance(node, ast.Attribute) and (node.attr.startswith("_") or node.attr in FORBIDDEN_ATTRS):
            violations.append(f"forbidden attribute: .{node.attr}")

    if not has_entry:
        violations.append("missing entry function generate_signals or generate_weights")
    return violations


def load_sdcard_file(path: pathlib.Path) -> dict | None:
    raw = json.loads(path.read_text(encoding="utf-8"))
    card = raw.get("card") if isinstance(raw.get("card"), dict) else raw
    code = str(card.get("code", "")).strip()
    issues = ast_audit(code)
    text_blob = "\n".join(
        [
            str(card.get("name", "")),
            str(card.get("summary", "")),
            str(card.get("prompt_dna", "")),
            code,
        ]
    )
    if COMPLIANCE_FORBIDDEN_RE.search(text_blob):
        issues.append("contains prohibited marketing/advisory/non-A-share wording")
    if SECRET_OR_PATH_RE.search(text_blob):
        issues.append("contains potential credential or local machine path")
    if issues:
        print(f"[SKIP] {path.name}: {'; '.join(issues)}", file=sys.stderr)
        return None
    req_mods = [
        m
        for m in card.get("required_modules", ["basic"])
        if isinstance(m, str) and m in ALLOWED_MODULES
    ] or ["basic"]
    return {
        "community_id": path.stem,
        "name": str(card.get("name", path.stem))[:36],
        "category": str(card.get("category", "量化研究"))[:16],
        "author": str(card.get("author", "@开源社区"))[:32],
        "license": str(card.get("license", "Apache-2.0"))[:24],
        "reference_tier": str(card.get("tier", "A"))[:8],
        "summary": str(card.get("summary", card.get("prompt_dna", "开源量化研究策略配方")))[:180],
        "prompt_dna": str(card.get("prompt_dna", "Community Open-Source Card"))[:160],
        "required_modules": req_mods,
        "spark_points": card.get("spark_points", [1.0, 1.0])[:24],
        "code": code,
    }


def main() -> int:
    if len(sys.argv) < 3:
        print(
            "usage: python scripts/export-community-index.py <cards_dir> <output_index.json>",
            file=sys.stderr,
        )
        return 2
    src_dir = pathlib.Path(sys.argv[1])
    out_file = pathlib.Path(sys.argv[2])
    items: list[dict] = []
    for p in sorted(src_dir.glob("*.sdcard.json")):
        entry = load_sdcard_file(p)
        if entry is not None:
            items.append(entry)

    payload = {
        "schema_version": "sparkdata.community_cards.v1",
        "generated_at": datetime.datetime.now(datetime.timezone.utc).strftime(
            "%Y-%m-%dT%H:%M:%SZ"
        ),
        "notice": "开源策略配方仅用于个人量化技术学习与本机回测验证，不构成投资建议。",
        "items": items,
    }
    out_file.parent.mkdir(parents=True, exist_ok=True)
    out_file.write_text(
        json.dumps(payload, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
    )
    print(f"Exported {len(items)} AST-verified community card(s) -> {out_file}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
