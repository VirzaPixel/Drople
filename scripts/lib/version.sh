#!/usr/bin/env bash
# Helper internal: menanyakan versi sebelum build, lalu menyimpan ke pubspec.yaml.
# Dipakai oleh build-apk.sh dan build-deb.sh. Tidak perlu dijalankan langsung.

PUBSPEC="$ROOT/app/pubspec.yaml"

_current_version() {
  awk -F': *' '/^version:/{print $2; exit}' "$PUBSPEC"
}

_is_semver() {
  [[ "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
}

resolve_version() {
  local full base build answer new_base
  full="$(_current_version)"
  base="${full%%+*}"
  build=""
  [[ "$full" == *+* ]] && build="${full#*+}"

  if [ -n "${DROPLE_VERSION:-}" ]; then
    new_base="$DROPLE_VERSION"
    if ! _is_semver "$new_base"; then
      echo "ERROR: DROPLE_VERSION '$new_base' harus format seperti 1.2.3" >&2
      exit 1
    fi
  elif [ ! -t 0 ]; then
    new_base="$base"
  else
    local patchv minorv majorv maj min pat
    IFS=. read -r maj min pat <<< "$base"
    patchv="$maj.$min.$((pat + 1))"
    minorv="$maj.$((min + 1)).0"
    majorv="$((maj + 1)).0.0"

    while :; do
      echo ""
      echo "Versi sebelumnya: $base"
      echo "  [Enter] pakai versi ini"
      echo "  [p] patch -> $patchv"
      echo "  [mi] minor -> $minorv"
      echo "  [ma] major -> $majorv"
      echo "  atau ketik versi baru (contoh: 1.2.0)"
      printf "Pilihan/versi: "
      read -r answer || true

      case "$answer" in
        ""|y|Y|ya|Ya|tidak-ubah) new_base="$base"; break ;;
        p|P|patch) new_base="$patchv"; break ;;
        mi|MI|minor) new_base="$minorv"; break ;;
        ma|MA|major) new_base="$majorv"; break ;;
        n|N|tidak)
          printf "Versi baru: "
          read -r answer || true
          if _is_semver "$answer"; then
            new_base="$answer"; break
          fi
          echo "Format salah. Gunakan format seperti 1.2.3."
          ;;
        *)
          if _is_semver "$answer"; then
            new_base="$answer"; break
          fi
          echo "Format salah. Gunakan format seperti 1.2.3."
          ;;
      esac
    done
  fi

  if [ -n "$build" ]; then
    full="$new_base+$build"
  else
    full="$new_base"
  fi

  if [ "$full" != "$(_current_version)" ]; then
    sed -i "s/^version: .*/version: $full/" "$PUBSPEC"
    echo "Versi diperbarui: $(_current_version)  (pubspec.yaml)"
  else
    echo "Versi dipakai: $full"
  fi

  RESOLVED_VERSION="$new_base"
  RESOLVED_FULL="$full"
}
