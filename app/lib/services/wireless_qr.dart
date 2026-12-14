import 'dart:convert';

/// Payload QR Wireless Debugging `DRO2:`.
///
/// Isinya menggabungkan payload pairing Drople (`DRO1:`) dengan info port ADB
/// nirkabel HP, sehingga satu pindaian bisa pairing sekaligus membuka tunnel.
class WirelessQrPayload {
  const WirelessQrPayload({
    required this.pairing,
    required this.ip,
    required this.port,
    required this.peerId,
    required this.name,
  });

  final String pairing;
  final String ip;
  final int port;
  final String peerId;
  final String name;

  String get endpoint {
    final host = ip.trim();
    if (host.isEmpty) return '$port';
    return '$host:$port';
  }
}

class WirelessQr {
  static const String prefix = 'DRO2:';

  static bool isWireless(String raw) =>
      raw.trim().toUpperCase().startsWith(prefix);

  static String encode({
    required String pairing,
    required String ip,
    required int port,
    required String peerId,
    required String name,
  }) {
    final json = jsonEncode({
      'v': 1,
      'pairing': pairing,
      'ip': ip,
      'port': port,
      'peer_id': peerId,
      'name': name,
    });
    final body = base64Url.encode(utf8.encode(json)).replaceAll('=', '');
    return '$prefix$body';
  }

  static WirelessQrPayload? tryParse(String raw) {
    try {
      final trimmed = raw.trim();
      if (!isWireless(trimmed)) return null;
      final body = trimmed.substring(prefix.length);
      if (body.isEmpty) return null;
      final padded = body.padRight((body.length + 3) ~/ 4 * 4, '=');
      final decoded = utf8.decode(base64Url.decode(padded));
      final map = jsonDecode(decoded) as Map<String, dynamic>;
      final pairing = (map['pairing'] as String? ?? '').trim();
      if (!pairing.toUpperCase().startsWith('DRO1:')) return null;
      final port = (map['port'] as num?)?.toInt() ?? 0;
      return WirelessQrPayload(
        pairing: pairing,
        ip: (map['ip'] as String? ?? '').trim(),
        port: port >= 1 && port <= 65535 ? port : 0,
        peerId: (map['peer_id'] as String? ?? '').trim(),
        name: (map['name'] as String? ?? '').trim(),
      );
    } catch (_) {
      return null;
    }
  }
}
