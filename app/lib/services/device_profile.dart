import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../ffi/drople_bindings.dart';

/// Nama yang diiklankan ke perangkat lain. Nama kustom (jika ada) ditambah
/// nama sistem (Ubuntu, model HP, dll.) supaya mudah dibedakan.
String advertisedDeviceName(String systemName, [String? customName]) {
  final system = systemName.trim();
  final custom = customName?.trim() ?? '';
  if (custom.isEmpty) {
    return system.isEmpty ? 'Perangkat Drople' : system;
  }
  if (system.isEmpty || custom.toLowerCase() == system.toLowerCase()) {
    return _limitName(custom);
  }
  if (system.toLowerCase().startsWith(custom.toLowerCase())) {
    return _limitName(system);
  }
  return _limitName('$custom · $system');
}

String _limitName(String value) {
  if (value.length <= 48) return value;
  return '${value.substring(0, 47).trimRight()}…';
}

/// Menyimpan dan memuat nama pengguna/perangkat dari tabel `users` SQLite.
/// Nama kosong berarti pakai nama perangkat dari sistem.
class DeviceProfile {
  DeviceProfile._();

  static final DeviceProfile instance = DeviceProfile._();

  String? _customName;

  String? get customName => _customName;
  bool get hasCustomName => _customName != null && _customName!.isNotEmpty;

  String advertised(String systemName) =>
      advertisedDeviceName(systemName, _customName);

  Future<void> load() async {
    try {
      final dbName = DropleBindings.instance.userGetName().trim();
      if (dbName.isNotEmpty) {
        _customName = dbName;
        return;
      }
      // Migrasi sekali jalan dari file JSON lama jika ada.
      final legacy = await _readLegacyJsonName();
      if (legacy != null && legacy.isNotEmpty) {
        _customName = legacy;
        DropleBindings.instance.userSetName(legacy);
      } else {
        _customName = null;
      }
    } catch (_) {}
  }

  Future<void> save({String? customName}) async {
    final name = customName?.trim();
    _customName = (name == null || name.isEmpty) ? null : name;
    DropleBindings.instance.userSetName(_customName ?? '');
  }

  Future<String?> _readLegacyJsonName() async {
    try {
      final dir = await getApplicationSupportDirectory();
      final file = File(
        '${dir.path}${Platform.pathSeparator}device_profile.json',
      );
      if (!await file.exists()) return null;
      final json = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      final name = (json['custom_name'] as String?)?.trim();
      return (name == null || name.isEmpty) ? null : name;
    } catch (_) {
      return null;
    }
  }
}
