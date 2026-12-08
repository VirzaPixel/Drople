import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/l10n.dart';
import '../models/peer.dart';
import '../services/drople_network.dart';
import '../theme/app_theme.dart';
import '../widgets/ui.dart';

/// Panel Wireless Debugging: satu aksi utama untuk membuka port TCP lokal
/// lalu melakukan handshake ADB ke perangkat Android yang sudah ter-pairing.
class DiagnosticsScreen extends StatefulWidget {
  const DiagnosticsScreen({
    super.key,
    required this.network,
    this.embedded = false,
  });

  final DropleNetwork network;
  final bool embedded;

  @override
  State<DiagnosticsScreen> createState() => _DiagnosticsScreenState();
}

class _DiagnosticsScreenState extends State<DiagnosticsScreen> {
  final TextEditingController _adbPort = TextEditingController(text: '5555');
  AdbTunnelStatus? _adbStatus;
  List<PeerEntry> _pairedPeers = const [];
  String? _selectedPeerId;
  String? _adbOutput;
  bool _togglingTunnel = false;
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _load();
    _ticker = Timer.periodic(const Duration(seconds: 2), (_) => _load());
  }

  void _load() {
    try {
      AdbTunnelStatus? status;
      try {
        status = widget.network.adbTunnelStatus();
      } catch (_) {}
      List<PeerEntry> paired = const [];
      try {
        paired = widget.network.listPeers().where((p) => p.paired).toList();
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _adbStatus = status;
        _pairedPeers = paired;
        if (paired.isEmpty) {
          _selectedPeerId = null;
        } else if (_selectedPeerId == null ||
            paired.every((p) => p.id != _selectedPeerId)) {
          _selectedPeerId = paired.first.id;
        }
      });
    } catch (_) {}
  }

  int _parsedAdbPort() {
    final parsed = int.tryParse(_adbPort.text.trim()) ?? 5555;
    if (parsed < 1 || parsed > 65535) return 5555;
    return parsed;
  }

  Future<void> _toggleAdbTarget(bool enabled) async {
    final port = _parsedAdbPort();
    try {
      widget.network.setAdbTarget(enabled: enabled, port: port);
      _load();
    } catch (e) {
      _toast('$e');
    }
  }

  Future<void> _toggleAdbTunnel() async {
    if (_togglingTunnel) return;
    final active = _adbStatus?.tunnelActive == true;
    setState(() => _togglingTunnel = true);
    try {
      if (active) {
        await widget.network.stopAdbTunnel();
        if (mounted) {
          setState(() => _adbOutput = null);
        }
      } else {
        final peerId = _selectedPeerId;
        if (peerId == null) return;
        final res = await widget.network.startAdbTunnel(
          peerId: peerId,
          targetPort: _parsedAdbPort(),
        );
        if (mounted) {
          setState(() => _adbOutput = res.adbOutput);
        }
      }
      _load();
    } catch (e) {
      if (mounted) _toast('$e');
    } finally {
      if (mounted) setState(() => _togglingTunnel = false);
    }
  }

  Future<void> _copy(String value, String label) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    _toast(context.l10n.t('diagnostics.copied', {'label': label}));
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = context.l10n;

    return Scaffold(
      appBar: widget.embedded
          ? null
          : AppBar(title: Text(l.t('diagnostics.title'))),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
              children: [
                SectionHeader(
                  title: l.t('diagnostics.title'),
                  subtitle: l.t('diagnostics.subtitle'),
                  trailing: IconButton(
                    tooltip: l.t('diagnostics.refresh'),
                    onPressed: _load,
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                ),
                const SizedBox(height: 12),
                _adbTunnelCard(theme),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _adbTunnelCard(ThemeData theme) {
    final l = context.l10n;
    final status = _adbStatus;
    if (Platform.isAndroid) {
      final enabled = status?.targetEnabled ?? false;
      final port = status?.targetPort ?? _parsedAdbPort();
      return AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.phonelink_setup_rounded,
                  size: 18,
                  color: enabled
                      ? AppColors.primary
                      : AppColors.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    l.t('adb.targetTitle'),
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                Switch(value: enabled, onChanged: _toggleAdbTarget),
              ],
            ),
            const SizedBox(height: 6),
            Text(l.t('adb.targetSubtitle'), style: theme.textTheme.bodySmall),
            const SizedBox(height: 12),
            TextField(
              controller: _adbPort,
              enabled: !enabled,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: l.t('adb.portLabel'),
                hintText: l.t('adb.portHint'),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              enabled
                  ? l.t('adb.targetOn', {'port': '$port'})
                  : l.t('adb.targetOff'),
              style: theme.textTheme.labelSmall?.copyWith(
                color: enabled ? AppColors.primary : AppColors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      );
    }

    if (_pairedPeers.isEmpty) {
      return AppCard(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(
              Icons.usb_rounded,
              size: 18,
              color: AppColors.onSurfaceVariant,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                l.t('adb.noPairedPeer'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: AppColors.amber,
                ),
              ),
            ),
          ],
        ),
      );
    }

    final active = status?.tunnelActive == true;
    final localPort = status?.localPort ?? 0;
    final endpoint = '127.0.0.1:$localPort';
    final peer = _pairedPeers.firstWhere(
      (p) => p.id == _selectedPeerId,
      orElse: () => _pairedPeers.first,
    );

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.usb_rounded,
                size: 18,
                color: active ? AppColors.primary : AppColors.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Text(l.t('adb.title'), style: theme.textTheme.titleSmall),
            ],
          ),
          const SizedBox(height: 6),
          Text(l.t('adb.hostSubtitle'), style: theme.textTheme.bodySmall),
          const SizedBox(height: 12),
          if (_pairedPeers.length > 1)
            DropdownButtonFormField<String>(
              initialValue: _selectedPeerId,
              decoration: InputDecoration(labelText: l.t('adb.peerLabel')),
              items: _pairedPeers
                  .map(
                    (p) => DropdownMenuItem<String>(
                      value: p.id,
                      child: Text(p.displayName),
                    ),
                  )
                  .toList(),
              onChanged: active
                  ? null
                  : (v) => setState(() => _selectedPeerId = v),
            )
          else
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: AppColors.surfaceContainer.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.surfaceContainerHigh),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.smartphone_rounded,
                    size: 15,
                    color: AppColors.onSurfaceVariant,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      peer.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium,
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 10),
          TextField(
            controller: _adbPort,
            enabled: !active,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: l.t('adb.portLabel'),
              hintText: l.t('adb.portHint'),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 46,
            child: FilledButton.icon(
              onPressed: _togglingTunnel ? null : _toggleAdbTunnel,
              style: active
                  ? FilledButton.styleFrom(backgroundColor: AppColors.danger)
                  : null,
              icon: Icon(
                active ? Icons.stop_rounded : Icons.play_arrow_rounded,
              ),
              label: Text(l.t(active ? 'adb.stop' : 'adb.start')),
            ),
          ),
          if (active && localPort > 0) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: AppColors.primary.withValues(alpha: 0.35),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l.t('adb.active', {'endpoint': endpoint}),
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: AppColors.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: SelectableText(
                          'adb connect $endpoint',
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontFamily: 'monospace',
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: l.t('diagnostics.copy'),
                        onPressed: () => _copy(
                          'adb connect $endpoint',
                          l.t('adb.commandLabel'),
                        ),
                        icon: const Icon(Icons.copy_rounded, size: 17),
                      ),
                    ],
                  ),
                  if (_adbOutput != null && _adbOutput!.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(_adbOutput!, style: theme.textTheme.labelSmall),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _adbPort.dispose();
    super.dispose();
  }
}
