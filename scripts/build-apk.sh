#!/usr/bin/env bash
# Build APK Android. Semua langkah sudah diurutkan otomatis.
# Hasil: app/build/Drople.apk
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# shellcheck source=lib/version.sh
source "$ROOT/scripts/lib/version.sh"

[ -f "$HOME/.cargo/env" ] && source "$HOME/.cargo/env"

if [ -z "${ANDROID_NDK_HOME:-}" ]; then
  POSSIBLE_NDK="$(ls -d "${ANDROID_HOME:-$HOME/Android/Sdk}/ndk/"* "$HOME/Android/Sdk/ndk/"* /opt/android-sdk/ndk/* 2>/dev/null | sort -V | tail -n 1 || true)"
  if [ -n "$POSSIBLE_NDK" ]; then
    export ANDROID_NDK_HOME="$POSSIBLE_NDK"
    echo "NDK: $ANDROID_NDK_HOME"
  else
    echo "ERROR: Android NDK tidak ditemukan. Set ANDROID_NDK_HOME." >&2
    exit 1
  fi
fi

resolve_version

echo "[1/2] Compile Rust core untuk Android..."
JNI_DIR="$ROOT/app/android/app/src/main/jniLibs"
mkdir -p "$JNI_DIR"
cd "$ROOT/core"
cargo ndk -t arm64-v8a -t armeabi-v7a -t x86_64 -o "$JNI_DIR" build --release
find "$JNI_DIR" -name "libif_watch*.so" -delete 2>/dev/null || true

echo "[2/2] Build APK..."
cd "$ROOT/app"
flutter build apk --release
mkdir -p build
if [ -f build/app/outputs/flutter-apk/Drople.apk ]; then
  cp build/app/outputs/flutter-apk/Drople.apk build/Drople.apk
else
  cp build/app/outputs/flutter-apk/app-release.apk build/Drople.apk
fi

echo "Selesai: $ROOT/app/build/Drople.apk"
