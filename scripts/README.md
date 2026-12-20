# Scripts

Cukup ingat **dua perintah**:

```bash
# Build APK Android  -> app/build/Drople.apk
./scripts/build-apk.sh

# Build paket Debian -> app/build/Drople_<versi>_amd64.deb
./scripts/build-deb.sh
```

Urutan build sudah otomatis di dalam masing-masing skrip.

## Bersih-bersih cache

Setelah build/test berat atau selesai perubahan, jalankan:

```bash
./scripts/clean-cache.sh
```

Skrip ini menghapus cache/intermediate build-test (termasuk `core/target`,
`app/.dart_tool`, dan isi `app/build` selain installer final) tanpa menghapus
source, dependency, atau deliverable final. Aturan lengkapnya ada di `AGENTS.md`.

## Versi otomatis

Saat skrip dijalankan, versi sebelumnya (dari `app/pubspec.yaml`) ditampilkan lalu Anda ditanya mau pakai versi itu atau menaikkannya:

```
Versi sebelumnya: 1.0.0
  [Enter] pakai versi ini
  [p] patch -> 1.0.1
  [mi] minor -> 1.1.0
  [ma] major -> 2.0.0
  atau ketik versi baru (contoh: 1.2.0)
Pilihan/versi:
```

- Pilih/ketik versi → `pubspec.yaml` diperbarui otomatis.
- APK memakai versi itu; `.deb` memakai versi yang sama.
- Untuk CI/non-interaktif: `DROPLE_VERSION=1.2.0 ./scripts/build-deb.sh`.

## Isi folder

| File | Fungsi |
|------|--------|
| `build-apk.sh` | Build APK Android (core Android + Flutter APK) |
| `build-deb.sh` | Build paket Debian (core Linux + bundle + `.deb`) |
| `lib/build-core.sh` | Build Rust core saja (otomatis dipakai skrip di atas dan CMake) |
| `lib/version.sh` | Helper internal penanya versi (tidak perlu dijalankan) |

## Yang harus terpasang

- `flutter`
- `cargo`
- `dpkg-deb` (untuk .deb)
- Android NDK + `cargo ndk` (untuk APK)
