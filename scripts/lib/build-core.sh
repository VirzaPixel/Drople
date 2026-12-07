#!/usr/bin/env bash
# Compile Rust core (host) lalu salin lib ke app/native/.
# Dipakai otomatis oleh build-deb.sh dan CMake Linux.
# Pemakaian: scripts/lib/build-core.sh [release|debug]
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PROFILE="${1:-release}"

[ -f "$HOME/.cargo/env" ] && source "$HOME/.cargo/env"

cd "$ROOT/core"

case "$(uname -s)" in
  Linux*)   LIB_NAME="libdrople_core.so" ;;
  Darwin*)  LIB_NAME="libdrople_core.dylib" ;;
  MINGW*|MSYS*|CYGWIN*) LIB_NAME="drople_core.dll" ;;
  *)        LIB_NAME="libdrople_core.so" ;;
esac

if [ "$PROFILE" = "debug" ]; then
  cargo build
  SRC="$ROOT/core/target/debug/$LIB_NAME"
else
  cargo build --release
  SRC="$ROOT/core/target/release/$LIB_NAME"
fi

DEST="$ROOT/app/native"
mkdir -p "$DEST"
cp "$SRC" "$DEST/$LIB_NAME"

echo "Core ($PROFILE) -> $DEST/$LIB_NAME"
