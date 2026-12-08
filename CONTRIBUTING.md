# Contributing to SparkData Studio / 贡献指南

Thank you for your interest in contributing to **SparkData Studio**!  
感谢关注并参与 **SparkData Studio** 开源项目！

## Ways to Contribute / 参与方式

1. **Report Bugs & UX Issues**: Open an issue with your OS, reproduction steps, and console/backend error excerpts (never paste real API keys or broker CSVs).
2. **Share Open-Source Strategy Recipes (`.sdcard.json`)**: Follow [docs/COMMUNITY_CARDS.md](./docs/COMMUNITY_CARDS.md) to export sanitized, AST-verified strategy cards and submit a PR.
3. **Code & Documentation Improvements**: Rust backend (`crates/app`, `crates/harness`), Flutter Web workbench (`apps/flutter`), Market Profile extensions, and bilingual docs (`docs/`).

## Local Quality Gates (Required Before Opening a PR)

Please run the full local quality gates before submitting a Pull Request:

```bash
# 1. Zero-leak & secret sanitization check
python3 scripts/check-sanitization.py

# 2. Rust formatting, lint & unit tests
cargo fmt --all -- --check
cargo clippy --all-targets -- -D warnings
cargo test --workspace

# 3. Flutter Web static analysis, widget tests & offline release build
cd apps/flutter
flutter pub get
flutter analyze
flutter test
flutter build web --release --no-web-resources-cdn
```

## Community Standards & Safety Boundaries

- **Zero Credentials & Zero Personal Paths**: Never commit `.env`, real API keys, Webhook URLs, local SQLite databases, or developer absolute paths.
- **No Investment Advice / No Live Broker Password Collection**: Strategy recipes, prompts, and documentation must remain neutral technical research artifacts — never include buy/sell recommendations, price targets, return guarantees, or unofficial broker credential wrappers.
- **Strict Causality**: All strategy backtest contributions must pass static AST inspection and causal lookahead (`bars[:-10]`) verification.

## License

By contributing, you agree that your contributions will be licensed under the [Apache License 2.0](./LICENSE).
