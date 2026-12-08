#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
python3 scripts/check-sanitization.py
python3 scripts/check-artifact-budget.py
for script in scripts/*.sh tests/*.sh; do sh -n "$script"; done
cargo fmt --all -- --check
cargo clippy --all-targets -- -D warnings
cargo test --workspace
if [ -x "${SPARKDATA_STUDIO_HOME:-$HOME/.sparkdata-studio}/toolchains/flutter/bin/flutter" ] || [ -n "${FLUTTER_BIN:-}" ] || command -v flutter >/dev/null 2>&1; then
  (cd apps/flutter && sh ../../scripts/flutter.sh pub get && sh ../../scripts/flutter.sh analyze --no-pub && sh ../../scripts/flutter.sh test)
else
  printf '%s\n' 'SKIP: Flutter SDK is unavailable; no platform build was verified.'
fi
python3 scripts/check-artifact-budget.py
