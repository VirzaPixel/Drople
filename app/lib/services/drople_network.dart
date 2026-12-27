import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:device_info_plus/device_info_plus.dart';

import '../ffi/drople_bindings.dart';
import '../models/peer.dart';
import 'background_service.dart';
import 'device_profile.dart';

/// Wrapper jaringan P2P. Satu instance global dipakai seluruh aplikasi agar
/// koneksi peer tidak terputus saat berpindah halaman.
class DropleNetwork {
  DropleNetwork({DropleBindings? bindings}) : _injected = bindings;

  static final DropleNetwork shared = DropleNetwork();

  final DropleBindings? _injected;
  late final DropleBindings _bindings = _injected ?? DropleBindings.instance;

  static bool _started = false;
  static String? _deviceName;

  bool get isStarted => _started;
  String? get deviceName => _deviceName;

  Future<void> start({String? name}) async {
    if (_started) return;
    final resolved = await _resolveAdvertisedName(name);
    _deviceName = resolved;
    try {
      _bindings.setDeviceName(resolved);
    } catch (_) {}
    final rc = _injected == null
        ? await Isolate.run(() => DropleBindings.instance.networkStart())
        : _bindings.networkStart();
    if (rc != 0) {
      throw StateError('drople_network_start gagal (kode $rc)');
    }
    _started = true;
  }

  /// Memperbarui nama yang terlihat perangkat lain. Jaringan di-restart
  /// supaya identify/mDNS ikut memakai nama baru.
  Future<void> applyAdvertisedName({String? customName}) async {
    final resolved = await _resolveAdvertisedName(
      advertisedDeviceName(await _detectDeviceName(), customName),
    );
    _deviceName = resolved;
    try {
      _bindings.setDeviceName(resolved);
    } catch (_) {}
    if (!_started) return;
    await stop();
    await start(name: resolved);
  }

  Future<String> _resolveAdvertisedName(String? name) async {
    final custom = name?.trim();
    if (custom != null && custom.isNotEmpty) return custom;
    return advertisedDeviceName(
      await _detectDeviceName(),
      DeviceProfile.instance.customName,
    );
  }

  Future<void> stop({bool notifyPeers = false}) async {
    if (!_started) return;
    if (notifyPeers) {
      _bindings.networkStopGraceful();
    } else {
      _bindings.networkStop();
    }
    _started = false;
    await DropleBackgroundService.stop();
  }

  Future<String> systemDeviceName() => _detectDeviceName();

  Future<String> _detectDeviceName() async {
    try {
      final info = DeviceInfoPlugin();
      if (Platform.isAndroid) {
        final android = await info.androidInfo;
        return _titleCase('${android.manufacturer} ${android.model}');
      }
      if (Platform.isIOS) {
        final ios = await info.iosInfo;
        return ios.name.trim().isEmpty ? 'iPhone' : ios.name.trim();
      }
      if (Platform.isMacOS) {
        final mac = await info.macOsInfo;
        return mac.computerName.trim().isEmpty
            ? 'Mac'
            : mac.computerName.trim();
      }
      if (Platform.isWindows) {
        final win = await info.windowsInfo;
        return win.computerName.trim().isEmpty
            ? 'Windows'
            : win.computerName.trim();
      }
      if (Platform.isLinux) {
        final linux = await info.linuxInfo;
        final pretty = linux.prettyName.trim();
        final host = Platform.localHostname.trim();
        if (pretty.isNotEmpty &&
            host.isNotEmpty &&
            host.toLowerCase() != 'localhost' &&
            !pretty.toLowerCase().contains(host.toLowerCase())) {
          return '$host · $pretty';
        }
        if (pretty.isNotEmpty) return pretty;
        if (host.isNotEmpty) return host;
      }
    } catch (_) {}
    final host = Platform.localHostname.trim();
    return host.isEmpty ? 'Perangkat Drople' : host;
  }

  String _titleCase(String value) {
    final cleaned = value.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (cleaned.isEmpty) return 'Perangkat Drople';
    return cleaned
        .split(' ')
        .map((w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}')
        .join(' ');
  }

  String localPeerId() => _bindings.localPeerId();

  String localFingerprint() => _bindings.localFingerprint();

  String localShortCode() => _bindings.localShortCode();

  List<PeerEntry> listPeers() {
    final data = jsonDecode(_bindings.peersListJson()) as List<dynamic>;
    final localId = _bindings.localPeerId();
    final unique = <String, PeerEntry>{};
    for (final item in data) {
      final peer = PeerEntry.fromJson(item as Map<String, dynamic>);
      if (peer.id.isEmpty || peer.id == localId) continue;
      unique.putIfAbsent(peer.id, () => peer);
    }
    return unique.values.toList();
  }

  Future<String> startPairing() async => _bindings.pairingStart();

  Future<void> connectPairing(String code) async {
    final trimmed = code.trim();
    final shortCode =
        (trimmed.toUpperCase().startsWith('DRO1:')
                ? trimmed.substring(5)
                : trimmed)
            .replaceAll(RegExp(r'[\s-]'), '');
    final shouldWaitForDiscovery = shortCode.length <= 10;
    final deadline = DateTime.now().add(const Duration(seconds: 12));
    while (true) {
      try {
        if (_injected == null) {
          await Isolate.run(
            () => DropleBindings.instance.pairingConnect(trimmed),
          );
        } else {
          _bindings.pairingConnect(trimmed);
        }
        return;
      } on StateError catch (error) {
        final waitingForPeer =
            shouldWaitForDiscovery && error.message.contains('kode 16');
        if (!waitingForPeer || !DateTime.now().isBefore(deadline)) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 400));
      }
    }
  }

  List<({String id, String name})> pendingApprovals() {
    final data = jsonDecode(_bindings.pendingApprovalsJson()) as List<dynamic>;
    return data.map((item) {
      final request = item as Map<String, dynamic>;
      return (
        id: request['id'] as String,
        name: request['name'] as String? ?? '',
      );
    }).toList();
  }

  void approvePairing(String peerId) => _bindings.approvePairing(peerId);

  void rejectPairing(String peerId) => _bindings.rejectPairing(peerId);

  void disconnectPeer(String peerId) => _bindings.disconnectPeer(peerId);

  List<({String peerId, bool accepted})> takePairingNotifications() {
    final data =
        jsonDecode(_bindings.pairingNotificationsJson()) as List<dynamic>;
    return data.map((item) {
      final notification = item as Map<String, dynamic>;
      return (
        peerId: notification['peer_id'] as String,
        accepted: notification['accepted'] as bool,
      );
    }).toList();
  }

  Future<void> addRelay(String addr) async {
    _bindings.addRelay(addr);
  }

  /// Diagnostik koneksi: info peer lokal, alamat listen, dan state peer.
  NetworkDiagnostics diagnostics() {
    final data =
        jsonDecode(_bindings.networkDiagnosticsJson()) as Map<String, dynamic>;
    return NetworkDiagnostics.fromJson(data);
  }

  /// Menghubungkan langsung ke multiaddr (mode Wireless Debugging).
  void dialAddr(String addr) => _bindings.networkDialAddr(addr);

  AdbTunnelStatus adbTunnelStatus() {
    final data =
        jsonDecode(_bindings.adbTunnelStatusJson()) as Map<String, dynamic>;
    return AdbTunnelStatus.fromJson(data);
  }

  void setAdbTarget({required bool enabled, required int port}) {
    _bindings.adbSetTarget(enabled, port);
  }

  Future<int?> detectLocalAdbPort() async {
    try {
      final port = _injected == null
          ? await Isolate.run(() => DropleBindings.instance.adbDetectPort())
          : _bindings.adbDetectPort();
      return port > 0 ? port : null;
    } catch (_) {
      return null;
    }
  }

  Future<({int localPort, String? adbOutput})> startAdbTunnel({
    required String peerId,
    required int targetPort,
  }) async {
    // FFI ini bisa menunggu balasan probe ADB hingga belasan detik; jalankan
    // di isolate terpisah agar UI/Android main thread tidak ANR.
    final localPort = _injected == null
        ? await Isolate.run(
            () => DropleBindings.instance.adbTunnelStart(peerId, targetPort),
          )
        : _bindings.adbTunnelStart(peerId, targetPort);
    String? adbOutput;
    if (!Platform.isAndroid && !Platform.isIOS) {
      adbOutput = await _runAdb(['connect', '127.0.0.1:$localPort']);
    }
    return (localPort: localPort, adbOutput: adbOutput);
  }

  Future<void> stopAdbTunnel() async {
    try {
      final status = adbTunnelStatus();
      if (status.tunnelActive &&
          status.localPort > 0 &&
          !Platform.isAndroid &&
          !Platform.isIOS) {
        await _runAdb(['disconnect', '127.0.0.1:${status.localPort}']);
      }
    } catch (_) {}
    if (_injected == null) {
      await Isolate.run(() => DropleBindings.instance.adbTunnelStop());
    } else {
      _bindings.adbTunnelStop();
    }
  }

  Future<String?> runAdbPair(String hostPort, String code) async {
    if (Platform.isAndroid || Platform.isIOS) return null;
    return _runAdb(['pair', hostPort.trim(), code.trim()]);
  }

  Future<String?> _runAdb(List<String> args) async {
    try {
      final res = await Process.run('adb', args);
      final out = '${res.stdout}'.trim();
      final err = '${res.stderr}'.trim();
      if (out.isNotEmpty) return out;
      if (err.isNotEmpty) return err;
      return 'adb exited (${res.exitCode})';
    } catch (_) {
      return null;
    }
  }
}

class AdbTunnelStatus {
  const AdbTunnelStatus({
    required this.targetEnabled,
    required this.targetPort,
    required this.tunnelActive,
    required this.incomingActive,
    required this.localPort,
    this.peerId,
    required this.remotePort,
  });

  final bool targetEnabled;
  final int targetPort;
  final bool tunnelActive;
  final bool incomingActive;
  final int localPort;
  final String? peerId;
  final int remotePort;

  factory AdbTunnelStatus.fromJson(Map<String, dynamic> json) {
    return AdbTunnelStatus(
      targetEnabled: json['target_enabled'] as bool? ?? false,
      targetPort: (json['target_port'] as num?)?.toInt() ?? 5555,
      tunnelActive: json['tunnel_active'] as bool? ?? false,
      incomingActive: json['incoming_active'] as bool? ?? false,
      localPort: (json['local_port'] as num?)?.toInt() ?? 0,
      peerId: json['peer_id'] as String?,
      remotePort: (json['remote_port'] as num?)?.toInt() ?? 5555,
    );
  }
}
