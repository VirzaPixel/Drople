#!/usr/bin/env bash
# Build paket Debian (.deb). Semua langkah sudah diurutkan otomatis.
# Hasil: app/build/Drople_<versi>_<arch>.deb
#
# Versi ditanyakan otomatis (pakai sebelumnya / naikkan / ketik baru).
# Untuk non-interaktif: DROPLE_VERSION=1.0.0 DROPLE_ARCH=amd64 scripts/build-deb.sh
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# shellcheck source=lib/version.sh
source "$ROOT/scripts/lib/version.sh"

if ! command -v dpkg-deb >/dev/null 2>&1; then
  echo "ERROR: dpkg-deb tidak ada (install paket dpkg)." >&2
  exit 1
fi

resolve_version
VERSION="$RESOLVED_VERSION"
ARCH="${DROPLE_ARCH:-amd64}"
BUNDLE="$ROOT/app/build/linux/x64/release/bundle"
OUTPUT="$ROOT/app/build/Drople_${VERSION}_${ARCH}.deb"

echo "[1/3] Compile Rust core untuk Linux..."
"$ROOT/scripts/lib/build-core.sh" release

echo "[2/3] Build bundle Linux..."
cd "$ROOT/app"
flutter build linux --release

echo "[3/3] Bungkus jadi .deb..."
if ! command -v dpkg-deb >/dev/null 2>&1; then
  echo "ERROR: dpkg-deb tidak ada (install paket dpkg)." >&2
  exit 1
fi
if [ ! -x "$BUNDLE/drople" ]; then
  echo "ERROR: bundle tidak ditemukan: $BUNDLE" >&2
  exit 1
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
STAGE="$WORK/package"

install -d "$STAGE/opt/drople" "$STAGE/usr/bin" \
  "$STAGE/usr/share/applications" "$STAGE/usr/share/icons/hicolor/256x256/apps" \
  "$STAGE/DEBIAN"
cp -a "$BUNDLE/." "$STAGE/opt/drople/"
ln -s /opt/drople/drople "$STAGE/usr/bin/drople"

cat > "$STAGE/DEBIAN/control" <<EOF
Package: drople
Version: $VERSION
Section: utils
Priority: optional
Architecture: $ARCH
Maintainer: Drople
Description: Offline-first notes and peer-to-peer file transfer
EOF

cat > "$STAGE/usr/share/applications/drople.desktop" <<'EOF'
[Desktop Entry]
Name=Drople
Comment=Offline-first notes and peer-to-peer file transfer
Exec=/opt/drople/drople
Icon=drople
Terminal=false
Type=Application
Categories=Utility;
EOF

if [ -f "$ROOT/app/assets/logo.png" ]; then
  install -m 0644 "$ROOT/app/assets/logo.png" \
    "$STAGE/usr/share/icons/hicolor/256x256/apps/drople.png"
fi

mkdir -p "$(dirname "$OUTPUT")"
dpkg-deb --root-owner-group --build "$STAGE" "$OUTPUT"

echo "Selesai: $OUTPUT"
