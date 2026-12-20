# SparkData Studio

> Open-source, local-first personal AI quantitative research, trading constitution, strategy sandbox & A-share backtest workbench, powered by [SparkData](https://spark-data.cn) and open local BYOD data.

[中文文档 (README.zh-CN.md)](./README.zh-CN.md) · [Community Recipes Guide](./docs/COMMUNITY_CARDS.md) · [QMT/Ptrade Checklist](./docs/qmt-ptrade-checklist.md) · [Contributing](./CONTRIBUTING.md) · [Security Policy](./SECURITY.md) · [SparkData Platform](https://spark-data.cn) · [API Reference](https://spark-data.cn/api-reference) · [Python SDK & Examples](https://github.com/sparkdata-cn/sparkdata-examples)

## Workbench Preview (Deep Space Dark Default · Warm Paper Light Optional)

| Overview · Paper Assets, Active Strategy Pulse & Stock Pool | Data Hub · 8 SparkData Modules & Local BYOD Mount |
| :---: | :---: |
| ![Overview (Dark)](./docs/images/overview-dark.png) | ![Data Hub (Dark)](./docs/images/data-hub-dark.png) |
| **Investment Research · AI Workstations & Objective Audit** | **Strategy Workshop · Red/Blue AI Desks & Multi-Mode Builder** |
| ![Investment Research (Dark)](./docs/images/research-dark.png) | ![Strategy Workshop (Dark)](./docs/images/ai-lab-dark.png) |
| **Strategy Workshop · 6-Gate Verification Flow & Report Card** | **Run Center · Strategy Library & Pre-Launch Data Preflight** |
| ![Strategy Verification Gates (Dark)](./docs/images/ai-lab-arena-dark.png) | ![Run Center & Strategy Library (Dark)](./docs/images/strategy-library-dark.png) |

## Why SparkData Studio?

SparkData Studio combines a **single-binary Rust local engine** (`sparkdata-studio`), a **native desktop WebView shell** (zero console black box on Windows/macOS, synchronized startup & shutdown), and an **isolated UTF-8 Python strategy sandbox** (`python -I -X utf8`) so individual quant builders can move from trading rules to audited, reproducible A-share/ETF strategies completely on their own machine:

- **Native Desktop Window & Single Binary**: Flutter Web assets are embedded inside the Rust binary at compile time (`crates/app/build.rs`). On Windows and macOS, double-clicking `sparkdata-studio` opens a standalone native desktop window directly (closing the window shuts down the local `127.0.0.1:8787` backend immediately to prevent orphan processes or unexpected API usage); Linux and `--browser` mode run seamlessly in your local browser.
- **Personal Trading Constitution (First-Class Guardrail)**: Define your reference capital, maximum account drawdown redline, single-position cap, ST / BSE / recent-IPO exclusions, custom stock blacklist, and personal battle-tested trading lessons once — automatically compiled into every AI strategy prompt (`{{交易宪法}}` / `{{风控红线}}` / `{{市场规则}}`), enforced during backtesting, and compiled into exported terminal risk guards.
- **Decoupled AI Station Personas, 2-Round Red/Blue Review & Concurrent Multi-Station Research**: Configure each Strategy Workshop or Investment Research workstation with plain-language style presets and optional local-only instructions (stored strictly in local SQLite, never exported in `.sdcard.json`), compiled via a 3-layer sandwich prompt engine that locks system schemas, AST sandbox rules, and your Trading Constitution. Strategy evolution runs a bounded 2-round Blue/Red review loop with 0ms AST pre-checks and tiered `blocker`/`advisory` circuit breakers; Investment Research runs single-station fast synthesis or dual-semaphore concurrent multi-station triage with transparent per-station model attribution.
- **Honest 3-Tier Data Ladder + Local BYOD (`CSV / Parquet`)**:
  - **Zero-Key Public Preview**: Try immediately with 11 public whitelist A-share symbols (~60 recent daily bars each, capped at `B` experience tier due to short sample length) and browse the live **8-module / 197-operation** catalog;
  - **One-Click OAuth Account Login (Recommended) or Manual API Key (`¥0` Free Tier + On-Demand Modules)**: Click **Sign in with SparkData** in the top bar (or Settings) to authorize via RFC 8628 Device Flow (`client_id=sparkdata-studio`, read-only `market-data:read`) in your system browser — no API Key copying required. Free accounts immediately unlock the **`basic`** module (full-market explicit-adjustment historical daily bars, `20 req/min`, up to `20` symbols/batch for `≥ 180`-bar holdout verification). When an action needs an unsubscribed module or higher quota, Studio prompts a direct deep link to [spark-data.cn/plans](https://spark-data.cn/plans) in your system browser and automatically refreshes & resumes your workflow once you return. Manual `SPARKDATA_API_KEY` remains fully supported in Settings and `.env`;
  - **Open Local BYOD**: Mount or import your own offline `CSV / Parquet` daily bar files directly in Data Hub with zero cloud account lock-in.
- **Deterministic A-Share Matching & Unified Inner-Loop Execution (`v0.23.0`)**:
  - **A-Share & ETF Rules SSOT (`ashare_rules` + `rust_decimal`)**: `Bar i-1` close signal -> `Bar i` open fill, T+1 settlement, 100-share board lots, full price-limit tiers (Main Board `10%`, ST/*ST `5%`, ChiNext `300/301` & STAR `688/689` & `588/589`/growth ETFs `20%`, BSE `30%`), full ETF (`51/56/58/15/16`) stamp-duty exemption, multi-asset union-date + causal LOCF suspension alignment, unified fee-inclusive cost & net realized P&L win rate, and `244`-day annualization;
  - **Unified Risk Policy & Hardened Paper Ledger**: Compiles Risk Center gears, hard guards (`g1..g6`: suspension/limit-up/down, ST ban, T+1, PIT earnings quiet window, daily loss stop, daily turnover budget), `hv20` volatility damping, and zero-`eval` whitelisted DIY caps into both backtests and the local paper ledger; persists peak equity for real L1/L2/L3 drawdown fuses, injects PIT financial/valuation factors when authorized, locks sell legs on suspension/limit-down, enforces bilateral slippage, same-day idempotency, Beijing `UTC+8` ledger clock, per-strategy sub-ledgers, per-constituent 30-day post-close incubation, and 15:15 auto-settlement with cold-start catchup;
  - **60/20/20 Frozen Holdout & Server-Side Trial Ledger**: Long-sample backtests isolate Train (60%), Validation (20%), and Frozen Holdout OOS (20%), while SQLite tracks cumulative `strategy_trial_ledger` attempts per symbol/timeframe so repeated retries face honest Deflated Sharpe Ratio (DSR) penalties;
  - **Zero Silent Degradation**: Missing Python runtimes, sandbox errors, or missing market data fail transparently with exact classification — synthetic demo bars cannot mint cards, and 30-day post-close paper incubation advances strictly on real daily closes + real Python sandbox signals.
- **Dual-Mode Broker CSV Diagnosis -> Constitution Feedback & Hardened L3 Scaffolds**:
  - Import offline broker delivery CSVs with automatic dual-mode analysis: cold-start **Standalone FIFO Behavioral Checkup** (closed-trade win rate, profit factor, realized P&L, short-term churn & deep-loss holding alerts even with zero paper-ledger history) or strict `[0, +3]`-day **Shadow Reconciliation** (unplanned buys, chase slippage, premature exits, missed signals) with 1-click **Constitution Revision Suggestions**;
  - **The Studio application itself never stores broker passwords, embeds live broker connections, or places live orders directly**. Exports auditable **QMT / miniQMT** and **Ptrade** scaffolds (single-asset, full executable multi-asset `generate_weights`, and unified `1..=12` multi-strategy single-script scaffolds preventing cross-script position overwrites) for users to review and run inside their own licensed broker terminals — locked by default to `REQUIRE_MANUAL_CONFIRM = True`, with local JSON persisted peak/daily-order state (graceful memory fallback on restricted terminals), `BAN_LOW_LIQUIDITY` / `BAN_LIMIT_CHASE` / `BAN_ST` / `BLACKLIST_SYMBOLS` filters, `MAX_SINGLE_ORDER_YUAN` / `MAX_DAILY_ORDERS` limits, `is_last_bar` debounce, and distinct `L1 / L2 (block new buys) / L3 (clear all)` circuit breakers.

## Quick Start

### Option 1: Download Prebuilt Single-Binary Release (Recommended)

Download the standalone archive (~25–28 MB compressed, Web assets pre-embedded) for your OS from [**GitHub Releases**](https://github.com/sparkdata-cn/sparkdata-studio/releases/latest):

- **Windows (`x86_64`)**: `sparkdata-studio-windows-x86_64.zip` — unzip and double-click `sparkdata-studio.exe` (opens native desktop window)
- **macOS (`arm64`)**: `sparkdata-studio-macos-arm64.tar.gz` — extract and run `./sparkdata-studio` (opens native desktop window)
- **Linux (`x86_64`)**: `sparkdata-studio-linux-x86_64.tar.gz` — extract and run `./sparkdata-studio` (opens local browser at `http://127.0.0.1:8787`)

> Pass `serve --bind 127.0.0.1:8787 --no-browser` or set `SPARKDATA_NO_BROWSER=1` for headless server mode. Install **Python 3.10+** on `PATH` to execute custom Python strategy code inside the isolated `-I -X utf8` AST sandbox (fully compatible with Simplified Chinese Windows `GBK` locales).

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

## Security & Privacy Architecture

- **Loopback-Only + Per-Process Session Token (`X-Studio-Session`)**: Strictly bound to `127.0.0.1` with `Host`, `Origin`, `Sec-Fetch-Site`, and an in-memory 256-bit `X-Studio-Session` token preventing unauthorized local background processes from invoking mutating or billable endpoints.
- **Platform-Honest Credential Protection**: On **Windows**, API keys and Webhook URLs are encrypted at rest via native Win32 **DPAPI (`CryptProtectData`)** bound to your OS user account; on **macOS / Linux / Docker**, credentials are isolated in restricted `0o600` files outside SQLite backups and `.sdcard.json` exports.
- **Zero-Credential UTF-8 Python Sandbox**: Runs `python -I -X utf8` over binary UTF-8 pipes with dual-layer AST + read-only proxy module whitelisting, cleared environment variables, 512 MB memory cap, and 15-second hard kill timeout (see [SECURITY.md](./SECURITY.md) for application-layer isolation boundaries).

## Documentation

- [Architecture & Security Boundaries](docs/architecture.md)
- [Local Development & Quality Gates](docs/development.md)
- [SparkData Capabilities, A-Share Rules & BYOD](docs/sparkdata-capabilities.md)
- [Model Presets, Environment Variables & Credential Protection](docs/settings.md)
- [QMT / miniQMT & Ptrade Local Integration Checklist](docs/qmt-ptrade-checklist.md)
- [Community Recipes Contribution Guide](docs/COMMUNITY_CARDS.md)
- [Python SDK (`sparkdata 0.3.0`) & Examples](https://github.com/sparkdata-cn/sparkdata-examples) · [Contributing Guide](CONTRIBUTING.md) · [Security Policy](SECURITY.md)

## Disclaimer

SparkData Studio is an open-source local quantitative research, backtesting, and data analysis workbench. All market data, financial indicators, backtest results, research recipe cards, AI outputs, and alert summaries are provided solely for technical research and educational purposes and do **not** constitute investment advice, securities recommendations, or live trading instructions. Historical backtest performance does not guarantee future results. Users deploying exported scaffolds in licensed broker terminals (such as QMT or Ptrade) are solely responsible for compliance with applicable exchange program-trading reporting and suitability rules.

## License

Licensed under the [Apache License 2.0](./LICENSE).
