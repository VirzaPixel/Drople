import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Menyimpan nama perangkat pilihan pengguna beserta status sudah ditanya
/// atau belum. Nama kosong berarti pakai nama perangkat dari sistem.
class DeviceProfile {
  DeviceProfile._();

  static final DeviceProfile instance = DeviceProfile._();

  String? _customName;
  bool _prompted = false;

  String? get customName => _customName;
  bool get needsPrompt => !_prompted;

  Future<void> load() async {
    try {
      final file = await _file();
      if (!await file.exists()) return;
      final json = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      final name = (json['custom_name'] as String?)?.trim();
      _customName = (name == null || name.isEmpty) ? null : name;
      _prompted = json['prompted'] as bool? ?? false;
    } catch (_) {}
  }

  Future<void> save({String? customName}) async {
    final name = customName?.trim();
    _customName = (name == null || name.isEmpty) ? null : name;
    _prompted = true;
    try {
      final file = await _file();
      await file.parent.create(recursive: true);
      await file.writeAsString(
        jsonEncode({'custom_name': _customName, 'prompted': true}),
        flush: true,
      );
    } catch (_) {}
  }

  Future<File> _file() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}${Platform.pathSeparator}device_profile.json');
  }
}
