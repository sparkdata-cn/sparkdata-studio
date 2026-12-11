#!/usr/bin/env bash
# 一键构建 SparkData Studio 零外置目录单二进制发行包（Linux / macOS）
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
PROFILE="${1:-release}"

echo "[1/3] Building Flutter Web assets (--no-web-resources-cdn)..."
(
  cd "$ROOT_DIR/apps/flutter"
  flutter build web --release --no-web-resources-cdn
)

echo "[2/3] Compiling single-binary sparkdata-studio with embedded Web assets..."
cd "$ROOT_DIR"
export SPARKDATA_EMBED_WEB=1
CARGO_DIR="${CARGO_HOME:-$HOME/.cargo}"
RUSTUP_DIR="${RUSTUP_HOME:-$HOME/.rustup}"
REMAP_FLAGS="--remap-path-prefix=${ROOT_DIR}=/sparkdata-studio --remap-path-prefix=${RUSTUP_DIR}=/rustup --remap-path-prefix=${CARGO_DIR}=/cargo"
if [ -d "${CARGO_DIR}/registry/src" ]; then
  for reg_sub in "${CARGO_DIR}/registry/src"/*; do
    if [ -d "$reg_sub" ]; then
      REMAP_FLAGS="${REMAP_FLAGS} --remap-path-prefix=${reg_sub}=/cargo/src"
    fi
  done
fi
export RUSTFLAGS="$REMAP_FLAGS"
if [ "$PROFILE" = "debug" ]; then
  cargo build --bin sparkdata-studio
  BIN_PATH="$ROOT_DIR/target/debug/sparkdata-studio"
else
  cargo build --release --bin sparkdata-studio
  BIN_PATH="$ROOT_DIR/target/release/sparkdata-studio"
fi

echo "[3/3] Staging standalone distribution package..."
OS_NAME="$(uname -s | tr '[:upper:]' '[:lower:]')"
ARCH_NAME="$(uname -m)"
OUT_DIR="$ROOT_DIR/dist/sparkdata-studio-${OS_NAME}-${ARCH_NAME}"
mkdir -p "$OUT_DIR"
cp "$BIN_PATH" "$OUT_DIR/sparkdata-studio"
chmod +x "$OUT_DIR/sparkdata-studio"
cp "$ROOT_DIR/LICENSE" "$OUT_DIR/LICENSE"
cp "$ROOT_DIR/README.md" "$OUT_DIR/README.md"
cp "$ROOT_DIR/README.zh-CN.md" "$OUT_DIR/README.zh-CN.md"
if [ -f "$ROOT_DIR/.env.example" ]; then
  cp "$ROOT_DIR/.env.example" "$OUT_DIR/.env.example"
fi
if [ -d "$ROOT_DIR/resources" ]; then
  rm -rf "$OUT_DIR/resources"
  cp -r "$ROOT_DIR/resources" "$OUT_DIR/resources"
fi

if command -v sha256sum >/dev/null 2>&1; then
  (cd "$OUT_DIR" && sha256sum sparkdata-studio > SHA256SUMS.txt)
elif command -v shasum >/dev/null 2>&1; then
  (cd "$OUT_DIR" && shasum -a 256 sparkdata-studio > SHA256SUMS.txt)
fi

EXPECTED_VER="sparkdata-studio $(sed -n 's/^version = "\(.*\)"/\1/p' "$ROOT_DIR/Cargo.toml" | head -1)"
ACTUAL_VER="$("$OUT_DIR/sparkdata-studio" --version | tr -d '\r')"
if [ "$ACTUAL_VER" != "$EXPECTED_VER" ]; then
  echo "ERROR: Packaged binary version mismatch! Expected '$EXPECTED_VER', got '$ACTUAL_VER'" >&2
  exit 1
fi
echo "Verified binary version: $ACTUAL_VER"

if python3 - "$OUT_DIR/sparkdata-studio" <<'PY'
import re, sys
data = open(sys.argv[1], "rb").read().decode("latin1")
for pat in (r"/home/[A-Za-z0-9._-]+/", r"/Users/[A-Za-z0-9._-]+/", r"/mnt/[a-z]/[A-Za-z0-9._-]+", r"rsproxy\.cn"):
    m = re.search(pat, data, re.IGNORECASE)
    if m:
        print(f"ERROR: Packaged binary leaked local path pattern '{pat}': {m.group(0)}", file=sys.stderr)
        sys.exit(1)
PY
then
  echo "Verified binary path sanitization: 0 local developer path leaks"
else
  exit 1
fi

echo "Done! Standalone single binary ready at: $OUT_DIR/sparkdata-studio"
echo "Run ./sparkdata-studio (no APP_WEB_ROOT needed) to open http://127.0.0.1:8787"
