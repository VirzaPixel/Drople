import 'dart:io';

import 'package:flutter/services.dart';

/// Mendeteksi port Wireless Debugging Android lewat MethodChannel lokal.
/// Mengembalikan 0 di platform non-Android atau bila port tidak tersedia.
class AdbWifiPort {
  static const MethodChannel _channel = MethodChannel('com.drople.drople/adb');

  static Future<int> detectWifiPort() async {
    if (!Platform.isAndroid) return 0;
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'detectWifiPort',
      );
      final port = (result?['port'] as num?)?.toInt() ?? 0;
      return port >= 1 && port <= 65535 ? port : 0;
    } catch (_) {
      return 0;
    }
  }

  /// Membuka halaman pengaturan Wireless Debugging. Android tidak mengizinkan
  /// aplikasi menyalakannya sendiri, jadi satu ketukan pengguna tetap perlu.
  static Future<bool> openWirelessDebuggingSettings() async {
    if (!Platform.isAndroid) return false;
    try {
      final opened = await _channel.invokeMethod<bool>(
        'openWirelessDebuggingSettings',
      );
      return opened ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Memberi tahu Android untuk menjaga koneksi Wireless Debugging tetap
  /// hidup (foreground service + wake/Wi-Fi lock + layar tetap menyala)
  /// selama tunnel ADB dari desktop aktif.
  static Future<void> setWirelessKeepAlive(bool enabled) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<bool>(
        'setWirelessKeepAlive',
        {'enabled': enabled},
      );
    } catch (_) {}
  }

  /// Alamat IPv4 non-loopback untuk ditampilkan di QR/panel.
  static Future<String> detectIpAddress() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
        includeLinkLocal: false,
      );
      final candidates = <InternetAddress>[
        for (final iface in interfaces)
          for (final addr in iface.addresses)
            if (addr.type == InternetAddressType.IPv4) addr,
      ];
      if (candidates.isEmpty) return '';
      for (final iface in interfaces) {
        final name = iface.name.toLowerCase();
        if (!name.contains('wlan') && !name.contains('wifi')) continue;
        for (final addr in iface.addresses) {
          if (addr.type == InternetAddressType.IPv4) return addr.address;
        }
      }
      return candidates.first.address;
    } catch (_) {
      return '';
    }
  }
}
