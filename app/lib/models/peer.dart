class PeerEntry {
  const PeerEntry({
    required this.id,
    required this.name,
    required this.lastSeen,
    required this.connected,
    this.latencyMs,
    required this.addresses,
    this.fingerprint = '',
    this.code = '',
    this.platform = '',
    this.paired = false,
    this.connecting = false,
    this.adbTargetEnabled = false,
    this.adbTargetPort = 0,
  });

  final String id;
  final String name;
  final int lastSeen;
  final bool connected;
  final int? latencyMs;
  final List<String> addresses;
  final String fingerprint;
  final String code;
  final String platform;
  /// Perangkat lain sudah menyetujui pairing.
  final bool paired;
  /// Permintaan pairing sedang menunggu persetujuan perangkat lain.
  final bool connecting;
  final bool adbTargetEnabled;
  final int adbTargetPort;

  factory PeerEntry.fromJson(Map<String, dynamic> json) {
    return PeerEntry(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? 'Perangkat tak dikenal',
      lastSeen: (json['last_seen'] as num?)?.toInt() ?? 0,
      connected: json['connected'] as bool? ?? false,
      latencyMs: (json['latency_ms'] as num?)?.toInt(),
      addresses:
          (json['addresses'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      fingerprint: json['fingerprint'] as String? ?? '',
      code: json['code'] as String? ?? '',
      platform: json['platform'] as String? ?? '',
      paired: json['paired'] as bool? ?? false,
      connecting: json['connecting'] as bool? ?? false,
      adbTargetEnabled: json['adb_target_enabled'] as bool? ?? false,
      adbTargetPort: (json['adb_target_port'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'last_seen': lastSeen,
      'connected': connected,
      'latency_ms': latencyMs,
      'addresses': addresses,
      'fingerprint': fingerprint,
      'code': code,
      'platform': platform,
      'paired': paired,
      'connecting': connecting,
      'adb_target_enabled': adbTargetEnabled,
      'adb_target_port': adbTargetPort,
    };
  }

  String get shortId => id.length > 8 ? id.substring(0, 8) : id;

  String get displayName {
    final trimmed = name.trim();
    if (trimmed.isNotEmpty) return trimmed;
    final shortCode = code.trim();
    if (shortCode.isNotEmpty) return 'Perangkat $shortCode';
    return 'Perangkat tak dikenal';
  }

  String get platformLabel {
    switch (platform.trim().toLowerCase()) {
      case 'android':
        return 'Android';
      case 'ios':
        return 'iOS';
      case 'linux':
        return 'Linux';
      case 'macos':
        return 'macOS';
      case 'windows':
        return 'Windows';
      default:
        return platform.trim();
    }
  }

  bool get looksLikePhone {
    final p = platform.trim().toLowerCase();
    if (p == 'android' || p == 'ios') return true;
    if (p == 'linux' || p == 'macos' || p == 'windows') return false;
    final n = name.toLowerCase();
    return [
      'iphone',
      'ipad',
      'galaxy',
      'pixel',
      'android',
      'phone',
      'redmi',
      'poco',
      'xiaomi',
    ].any(n.contains);
  }

  bool get looksLikeComputer {
    final p = platform.trim().toLowerCase();
    if (p == 'linux' || p == 'macos' || p == 'windows') return true;
    if (p == 'android' || p == 'ios') return false;
    final n = name.toLowerCase();
    return [
      'ubuntu',
      'debian',
      'fedora',
      'linux',
      'windows',
      'macbook',
      'imac',
      'laptop',
      'desktop',
      'thinkpad',
    ].any(n.contains);
  }

  String get statusText {
    if (connecting) return 'Menghubungkan...';
    if (paired) return connected ? 'Terhubung' : 'Offline';
    return 'Belum terhubung';
  }
}

/// Ringkasan diagnostik koneksi P2P (panel Wireless Debugging).
class NetworkDiagnostics {
  const NetworkDiagnostics({
    required this.running,
    required this.peerId,
    required this.code,
    required this.fingerprint,
    required this.listenAddrs,
    required this.peers,
  });

  final bool running;
  final String peerId;
  final String code;
  final String fingerprint;
  final List<String> listenAddrs;
  final List<PeerEntry> peers;

  factory NetworkDiagnostics.fromJson(Map<String, dynamic> json) {
    return NetworkDiagnostics(
      running: json['running'] as bool? ?? false,
      peerId: json['peer_id'] as String? ?? '',
      code: json['code'] as String? ?? '',
      fingerprint: json['fingerprint'] as String? ?? '',
      listenAddrs:
          (json['listen_addrs'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      peers:
          (json['peers'] as List<dynamic>?)
              ?.map((e) => PeerEntry.fromJson(e as Map<String, dynamic>))
              .toList() ??
          const [],
    );
  }
}
