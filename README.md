# SparkData Studio

> Open-source, local-first personal AI quantitative research, strategy sandbox & backtest workbench for China A-shares and ETFs, powered by [SparkData](https://spark-data.cn).

[中文文档 (README.zh-CN.md)](./README.zh-CN.md) · [Community Cards Guide](./docs/COMMUNITY_CARDS.md) · [Contributing](./CONTRIBUTING.md) · [Security Policy](./SECURITY.md) · [SparkData Platform](https://spark-data.cn) · [API Reference](https://spark-data.cn/api-reference) · [Python SDK & Examples](https://github.com/sparkdata-cn/sparkdata-examples)

## Workbench Preview (Warm Paper Light & Deep Space Dark)

| Data Hub · 3D Processing Core & 8 SparkData Modules | AI Strategy Lab · Multi-Model & Lego DNA Workshop |
| :---: | :---: |
| ![Data Hub (Light)](./docs/images/data-hub-light.png) | ![AI Strategy Lab (Dark)](./docs/images/ai-lab-dark.png) |
| **Strategy Library · 5:7 SSS Collectible Cards & Dossier** | **AI Strategy Lab · Snake-Flow Gate Arena & Sandbox** |
| ![Strategy Library SSS (Light)](./docs/images/strategy-sss-light.png) | ![AI Strategy Arena (Dark)](./docs/images/ai-lab-arena-dark.png) |
| **Overview · Market Regime & Unified Watchlist Pool** | **Research Dept · Multi-Agent Objective Audit** |
| ![Overview (Light)](./docs/images/overview-light.png) | ![Research Dept (Dark)](./docs/images/research-dark.png) |

## Why SparkData Studio?

SparkData Studio combines a **single-binary Rust local engine** (`sparkdata-studio`), an **embedded Flutter Web workbench**, and an **isolated Python strategy sandbox** so individual quant builders can move from raw ideas to audited, reproducible A-share/ETF strategies completely on their own machine:

- **Zero-Dependency Single Binary**: Flutter Web assets are embedded inside the Rust binary at compile time (`crates/app/build.rs`). Double-click or run `./sparkdata-studio` with no external web directory required — it binds exclusively to `127.0.0.1:8787` and opens your local browser automatically.
- **Zero-Key Instant Preview & Live 8-Module Data Hub**: Start immediately with public preview market data and the live **8-module / 197-operation** SparkData catalog. Add your own `SPARKDATA_API_KEY` anytime to unlock real **valuation (`pe_ttm`, `pb`)** and strictly causal **financial PIT (`roe_pit`, `rev_yoy_pit` aligned by disclosure date)** factor injection, cached in local SQLite WAL to prevent duplicate billing.
- **AI Strategy Research Lab (4 Creation Modes & Persistent Bounded Jobs)**:
  - **Lego Visual Builder & Free Prompt DNA**: 5 built-in strategy archetypes + hot-swappable 1–8 LLM gateway providers (`DeepSeek`, `Qwen`, `Gemini`, local **Ollama**, or any OpenAI-compatible endpoint) + SQLite-persisted bounded evolution jobs (`studio_bounded_jobs`, surviving page switches & reloads), snake-flow 3–10 customizable verification gates with open-gate bypass & SSS fairness cap, custom date-window / bear / high-vol stress tests, and intraday 60m/30m daily-derived T+1 simulation.
  - **Handcraft Strategy Cards**: Paste or upload your own `.py` strategy (with optional AI contract translation), run offline AST whitelist + `bars[:-10]` causal lookahead verification, and mint audited strategy cards (`SSS` / `S` / `A`).
  - **Multi-Asset ETF/Stock Cross-Sectional Rotation**: Pick or search 2–30 symbols across A-shares and ETFs, align common trading dates automatically, backtest `generate_weights(universe_bars, params)` in the `rust_decimal` engine (ETF stamp-duty exemption, 100-share lots, limit-up/down & suspension skips, equal-weight benchmark comparison, per-symbol attribution).
  - **Data Module Ablation A/B**: Measure genuine out-of-sample impact when layering `financial` or `valuation` PIT modules on top of base OHLCV bars (honest reporting of positive, neutral, or negative deltas).
- **Community Card Library (Open-Source Research Recipes)**: Browse built-in curated Apache-2.0 strategy cards, check local SparkData module readiness, and import safely into your private Strategy Library with mandatory local AST re-verification & source security review (`READY` status, `0%` quota, `0` incubation days).
- **Automated 15:15 Post-Close Shadow Incubation & Offline Broker CSV Reconciliation**: Built-in Beijing-time weekday (`15:15–15:45 UTC+8`) idempotent scheduler advances real post-close shadow incubation days (`0/30` to `30/30`) for active strategies, optionally pushes local-only summary cards to **Feishu / DingTalk / WeCom / Custom Webhooks** configured in Settings, and provides a 100% offline broker CSV delivery-slip reconciliation workbench computing exact fill slippage bps, fee diffs, and missed-order attribution.
- **Strict Live-Trading Physical Isolation**: Never stores broker passwords and never executes live broker orders. All execution flows are segregated into **L1** (local Webhook alert summaries), **L2** (local 30-day shadow ledger), and **L3** (auditable QMT / Ptrade / JSON templates with hardcoded `RiskGuard` circuit breakers for user-reviewed deployment in licensed broker terminals).

## Quick Start

### Option 1: Download Prebuilt Single-Binary Release (Recommended — Zero Compilation)

No Rust or Flutter toolchain required. Download the standalone archive (~25 MB, with Flutter Web assets pre-embedded) for your OS from [**GitHub Releases**](https://github.com/sparkdata-cn/sparkdata-studio/releases/latest):

- **Windows (`x86_64`)**: `sparkdata-studio-windows-x86_64.zip` — unzip and double-click `sparkdata-studio.exe`
- **macOS (`arm64`)**: `sparkdata-studio-macos-arm64.tar.gz` — extract and run `./sparkdata-studio`
- **Linux (`x86_64`)**: `sparkdata-studio-linux-x86_64.tar.gz` — extract and run `./sparkdata-studio`

> Running `sparkdata-studio` without arguments listens exclusively on `http://127.0.0.1:8787` and opens your default browser automatically. Pass `serve --bind 127.0.0.1:8787 --no-browser` or set `SPARKDATA_NO_BROWSER=1` for headless mode. Python 3.10+ on `PATH` is recommended to execute custom Python strategies inside the local AST sandbox.

### Option 2: Docker Compose

```bash
cp .env.example .env
docker compose up -d
```

Open **http://127.0.0.1:8787/** in your browser.

### Option 3: Build Single Binary from Source

Prerequisites: Rust (`1.88+`), Flutter SDK (`3.24+` with web enabled), Python `3.10+`.

**Windows (PowerShell):**

```powershell
powershell -ExecutionPolicy Bypass -File scripts/package-single-binary.ps1
.\dist\sparkdata-studio-windows-x64\sparkdata-studio.exe
```

**Linux / macOS:**

```bash
bash scripts/package-single-binary.sh
./dist/sparkdata-studio-*/sparkdata-studio
```

For live developer reload, run `sh scripts/dev.sh` (Linux/macOS) or `powershell -ExecutionPolicy Bypass -File scripts/dev.ps1` (Windows).

## Security & Privacy Architecture

- **Loopback-Only & CSRF Guarded**: Strictly bound to `127.0.0.1` with `Host`, `Origin`, and `Sec-Fetch-Site` enforcement.
- **Zero-Credential Sandbox**: Python strategy execution runs in a short-lived subprocess with dual-layer AST + read-only proxy module whitelisting, scrubbed environment variables (zero API keys passed), OS memory/CPU limits, concurrency throttling, and a 15-second hard kill timeout (application-layer defense-in-depth; see [SECURITY.md](./SECURITY.md) for isolation boundaries).
- **Local Secret Isolation**: API keys and Webhook URLs are stored locally with `0o600` permissions outside SQLite exports and never sent back in plaintext.

## Documentation

- [Architecture & Security Boundaries](docs/architecture.md)
- [Local Development & Quality Gates](docs/development.md)
- [SparkData Capabilities & Market Data Rules](docs/sparkdata-capabilities.md)
- [Model Presets, Environment Variables & Webhook Setup](docs/settings.md)
- [Community Cards Contribution Guide](docs/COMMUNITY_CARDS.md)
- [Contributing Guide](CONTRIBUTING.md) · [Security Policy](SECURITY.md)

## Disclaimer

SparkData Studio is an open-source local quantitative research, backtesting, and data analysis workbench. All market data, financial indicators, backtest results, AI outputs, and alert summaries are provided solely for technical research and educational purposes and do **not** constitute investment advice, securities recommendations, or live trading instructions. Historical backtest performance does not guarantee future results. Users connecting exported templates to licensed broker terminals (such as QMT or Ptrade) are solely responsible for compliance with applicable exchange program-trading reporting and suitability rules.

## License

Licensed under the [Apache License 2.0](./LICENSE).
