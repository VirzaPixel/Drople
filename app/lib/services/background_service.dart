import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Menjaga proses aplikasi tetap hidup di Android lewat foreground service,
/// sehingga koneksi P2P (dan transfer file) tetap berjalan saat aplikasi di
/// latar belakang. Sesi latar belakang dibatasi 30 menit; setelah itu service
/// berhenti dan peer aktif diputus oleh `HomeShell`.
///
/// Menekan Home tetap memakai sesi 30 menit tersebut. Menghapus kartu aplikasi
/// dari recent apps (task removed) menutup semuanya seketika: notifikasi
/// dihapus dan service berhenti, tanpa menunggu batas 30 menit. Status
/// [isRunning] akan bernilai `false` setelah itu (bila proses masih hidup).
///
/// Semua method aman dipanggil di platform non-Android: [start] mengembalikan
/// `false` dan [stop] tidak melakukan apa-apa.
class DropleBackgroundService {
  DropleBackgroundService._();

  static const MethodChannel _channel = MethodChannel(
    'com.drople.drople/background',
  );

  static bool get isSupported => Platform.isAndroid;

  /// Memulai foreground service + wake lock/Wi-Fi lock/multicast lock.
  ///
  /// Mengembalikan `true` bila service berhasil diminta berjalan, atau `false`
  /// bila platform tidak didukung, izin/OS menolak, atau terjadi
  /// [PlatformException]. Error tidak ditelan diam-diam: selalu di-log.
  static Future<bool> start() async {
    if (!isSupported) return false;
    try {
      final bool? started = await _channel.invokeMethod<bool>('start');
      return started ?? false;
    } on PlatformException catch (e, st) {
      debugPrint('DropleBackgroundService.start gagal: $e\n$st');
      return false;
    } on MissingPluginException catch (e) {
      debugPrint('DropleBackgroundService.start: channel tidak tersedia: $e');
      return false;
    }
  }

  /// Menghentikan foreground service dan melepas semua lock.
  static Future<void> stop() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<bool>('stop');
    } on PlatformException catch (e, st) {
      debugPrint('DropleBackgroundService.stop gagal: $e\n$st');
    } on MissingPluginException catch (e) {
      debugPrint('DropleBackgroundService.stop: channel tidak tersedia: $e');
    }
  }

  /// `true` bila foreground service sedang aktif di proses ini.
  ///
  /// Mengembalikan `false` di platform non-Android atau bila status tidak bisa
  /// dibaca.
  static Future<bool> isRunning() async {
    if (!isSupported) return false;
    try {
      final bool? running = await _channel.invokeMethod<bool>('isRunning');
      return running ?? false;
    } on PlatformException catch (e, st) {
      debugPrint('DropleBackgroundService.isRunning gagal: $e\n$st');
      return false;
    } on MissingPluginException catch (e) {
      debugPrint('DropleBackgroundService.isRunning: channel tidak tersedia: $e');
      return false;
    }
  }
}
