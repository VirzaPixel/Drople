#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

APP_BUILD="$ROOT/app/build"

# Bersihkan cache/intermediate di app/build tanpa menghapus installer final.
if [ -d "$APP_BUILD" ]; then
  find "$APP_BUILD" -mindepth 1 -maxdepth 1 \
    ! -name 'Drople.apk' \
    ! -name 'Drople_*.deb' \
    -exec rm -rf -- {} +
fi

rm -rf -- \
  "$ROOT/core/target" \
  "$ROOT/app/.dart_tool" \
  "$ROOT/app/android/.gradle" \
  "$ROOT/app/linux/flutter/ephemeral" \
  "$ROOT/app/windows/flutter/ephemeral" \
  "$ROOT/docs/.vite" \
  "$ROOT/docs/node_modules/.vite"

echo "Cache build/test dibersihkan; installer final dipertahankan."
