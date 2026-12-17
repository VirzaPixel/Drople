import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/l10n.dart';
import '../models/peer.dart';
import '../services/adb_wifi_port.dart';
import '../services/drople_network.dart';
import '../theme/app_theme.dart';
import '../widgets/ui.dart';

/// Panel Wireless Debugging: di HP menjadi target ADB, di desktop menjadi
/// host yang membuka port TCP lokal lalu handshake ke HP ter-pairing.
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

class _DiagnosticsScreenState extends State<DiagnosticsScreen>
    with WidgetsBindingObserver {
  final TextEditingController _adbPort = TextEditingController();
  AdbTunnelStatus? _adbStatus;
  List<PeerEntry> _pairedPeers = const [];
  String? _selectedPeerId;
  String? _adbOutput;
  bool _togglingTunnel = false;
  Timer? _ticker;
  Timer? _portTicker;
  int? _detectedPort;
  String _detectedIp = '';
  bool _detectingPort = false;
  bool _syncingPort = false;
  bool _manualPortExpanded = false;
  int? _manualPort;
  bool _wirelessKeepAlive = false;
  int _lastSyncedHostPort = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _ticker = Timer.periodic(const Duration(seconds: 2), (_) => _load());
    if (Platform.isAndroid) {
      _detectPort();
      _portTicker = Timer.periodic(
        const Duration(seconds: 1),
        (_) => _detectPort(),
      );
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && Platform.isAndroid) {
      _detectPort();
    }
  }

  Future<void> _detectPort() async {
    if (!Platform.isAndroid || _detectingPort) return;
    _detectingPort = true;
    int port = 0;
    String ip = '';
    try {
      port = await AdbWifiPort.detectWifiPort();
    } catch (_) {}
    if (port <= 0) {
      try {
        port = await widget.network.detectLocalAdbPort() ?? 0;
      } catch (_) {}
    }
    try {
      ip = await AdbWifiPort.detectIpAddress();
    } catch (_) {}
    _detectingPort = false;
    if (!mounted) return;
    if (_detectedPort != port || _detectedIp != ip) {
      setState(() {
        _detectedPort = port;
        _detectedIp = ip;
      });
    }
    if (port > 0) {
      await _syncDetectedPort(port);
    }
  }

  Future<void> _syncDetectedPort(int port) async {
    if (_syncingPort) return;
    final status = _adbStatus;
    if (status?.tunnelActive == true) return;
    if (status?.targetEnabled == true && status?.targetPort == port) return;
    _syncingPort = true;
    try {
      widget.network.setAdbTarget(enabled: true, port: port);
    } catch (_) {
      return;
    } finally {
      _syncingPort = false;
    }
    _load();
  }

  void _syncWirelessKeepAlive(AdbTunnelStatus? status) {
    if (!Platform.isAndroid) return;
    final wanted = status?.incomingActive ?? false;
    if (wanted == _wirelessKeepAlive) return;
    _wirelessKeepAlive = wanted;
    unawaited(AdbWifiPort.setWirelessKeepAlive(wanted));
  }

  void _load() {
    try {
      AdbTunnelStatus? status;
      try {
        status = widget.network.adbTunnelStatus();
      } catch (_) {}
      _syncWirelessKeepAlive(status);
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
          final phones = paired.where((p) => p.looksLikePhone).toList();
          _selectedPeerId =
              (phones.length == 1 ? phones.first : paired.first).id;
        }
        if (!Platform.isAndroid && _selectedPeerId != null) {
          final selected = paired.where((p) => p.id == _selectedPeerId);
          final syncedPort =
              selected.isNotEmpty ? selected.first.adbTargetPort : 0;
          if (syncedPort > 0 &&
              (_adbPort.text.trim().isEmpty ||
                  _adbPort.text.trim() == '$_lastSyncedHostPort')) {
            _adbPort.text = '$syncedPort';
            _lastSyncedHostPort = syncedPort;
          }
        }
      });
    } catch (_) {}
  }

  /// Host memakai 0 = otomatis; nilai manual hanya dipakai bila diisi.
  int _hostTargetPort() {
    final parsed = int.tryParse(_adbPort.text.trim());
    if (parsed == null || parsed < 1 || parsed > 65535) return 0;
    return parsed;
  }

  void _applyManualPort() {
    final port = int.tryParse(_adbPort.text.trim());
    if (port == null || port < 1 || port > 65535) {
      _toast(context.l10n.t('adb.portInvalid'));
      return;
    }
    try {
      widget.network.setAdbTarget(enabled: true, port: port);
      setState(() => _manualPort = port);
      _load();
    } catch (e) {
      _toast('$e');
    }
  }

  Future<void> _openWirelessSettings() async {
    final opened = await AdbWifiPort.openWirelessDebuggingSettings();
    if (!mounted) return;
    if (!opened) {
      _toast(context.l10n.t('adb.wirelessSettingsFailed'));
      return;
    }
    await _detectPort();
  }

  Future<void> _toggleAdbTunnel() async {
    if (_togglingTunnel) return;
    final active = _adbStatus?.tunnelActive == true;
    setState(() => _togglingTunnel = true);
    String? failure;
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
          targetPort: _hostTargetPort(),
        );
        if (mounted) {
          setState(() => _adbOutput = res.adbOutput);
        }
      }
      _load();
    } catch (e) {
      failure = e is StateError ? e.message : '$e';
    } finally {
      if (mounted) setState(() => _togglingTunnel = false);
    }
    if (failure != null && mounted && !active) {
      final retry = await _showTunnelFailure(failure);
      if (retry == true && mounted) {
        await _toggleAdbTunnel();
      }
    }
  }

  Future<bool?> _showTunnelFailure(String message) {
    final l = context.l10n;
    final theme = Theme.of(context);
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l.t('adb.failTitle')),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.danger.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: AppColors.danger.withValues(alpha: 0.35),
                  ),
                ),
                child: Text(
                  message,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: AppColors.danger,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                l.t('adb.failHint'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: AppColors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l.t('adb.cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l.t('adb.retry')),
          ),
        ],
      ),
    );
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
    if (Platform.isAndroid) return _androidWirelessCard(theme);
    return _hostTunnelCard(theme);
  }

  Widget _androidWirelessCard(ThemeData theme) {
    final l = context.l10n;
    final detected = _detectedPort ?? 0;
    final effectivePort = detected > 0 ? detected : (_manualPort ?? 0);
    final active = effectivePort > 0;
    final endpoint = active
        ? (_detectedIp.isEmpty
              ? '$effectivePort'
              : '$_detectedIp:$effectivePort')
        : '';
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                active
                    ? Icons.wifi_tethering_rounded
                    : Icons.wifi_tethering_off_rounded,
                size: 18,
                color: active ? AppColors.primary : AppColors.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  l.t('adb.wirelessTitle'),
                  style: theme.textTheme.titleSmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            active
                ? l.t('adb.wirelessStatusOn', {'endpoint': endpoint})
                : l.t('adb.wirelessStatusOff'),
            style: theme.textTheme.labelMedium?.copyWith(
              color: active ? AppColors.primary : AppColors.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 10),
          if (active)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: AppColors.primary.withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: SelectableText(
                      endpoint,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontFamily: 'monospace',
                        color: AppColors.primary,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: l.t('diagnostics.copy'),
                    onPressed: () => _copy(endpoint, l.t('adb.wirelessTitle')),
                    icon: const Icon(Icons.copy_rounded, size: 17),
                  ),
                ],
              ),
            )
          else ...[
            Text(
              l.t('adb.wirelessPortUnknown'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppColors.amber,
              ),
            ),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: EdgeInsets.zero,
              title: Text(
                l.t('adb.manualSetup'),
                style: theme.textTheme.labelMedium,
              ),
              subtitle: Text(
                l.t('adb.portHint'),
                style: theme.textTheme.labelSmall?.copyWith(
                  color: AppColors.onSurfaceVariant,
                ),
              ),
              children: [
                TextField(
                  controller: _adbPort,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: l.t('adb.portLabel'),
                    hintText: l.t('adb.portHint'),
                  ),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: _applyManualPort,
                    child: Text(l.t('editor.save')),
                  ),
                ),
              ],
            ),
          ],
          if (!active) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 46,
              child: FilledButton.icon(
                onPressed: _openWirelessSettings,
                icon: const Icon(Icons.settings_rounded),
                label: Text(l.t('adb.wirelessEnable')),
              ),
            ),
          ],
          const SizedBox(height: 8),
          Text(
            l.t('adb.wirelessOneLine'),
            style: theme.textTheme.labelSmall?.copyWith(
              color: AppColors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _hostTunnelCard(ThemeData theme) {
    final l = context.l10n;
    final status = _adbStatus;
    final active = status?.tunnelActive == true;
    final localPort = status?.localPort ?? 0;
    final remotePort = status?.remotePort ?? 0;
    final endpoint = '127.0.0.1:$localPort';
    final hasPeer = _pairedPeers.isNotEmpty;
    final peer = hasPeer
        ? _pairedPeers.firstWhere(
            (p) => p.id == _selectedPeerId,
            orElse: () => _pairedPeers.first,
          )
        : null;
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
          if (!hasPeer)
            Text(
              l.t('adb.noPairedPeer'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppColors.amber,
              ),
            )
          else ...[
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
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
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
                        l.t('adb.deviceLabel', {
                          'device': peer?.displayName ?? '',
                        }),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium,
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 4),
            if (peer != null && peer.adbTargetEnabled && peer.adbTargetPort > 0)
              Padding(
                padding: const EdgeInsets.only(top: 6, bottom: 4),
                child: Row(
                  children: [
                    const Icon(
                      Icons.check_circle_outline_rounded,
                      size: 15,
                      color: AppColors.primary,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        l.t('adb.portReceived', {
                          'port': '${peer.adbTargetPort}',
                        }),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: AppColors.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              )
            else
              ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: EdgeInsets.zero,
              initiallyExpanded: _manualPortExpanded,
              onExpansionChanged: (v) =>
                  setState(() => _manualPortExpanded = v),
              title: Text(
                l.t('adb.manualSetup'),
                style: theme.textTheme.labelMedium,
              ),
              subtitle: Text(
                l.t('adb.portAutoHint'),
                style: theme.textTheme.labelSmall?.copyWith(
                  color: AppColors.onSurfaceVariant,
                ),
              ),
              children: [
                TextField(
                  controller: _adbPort,
                  enabled: !active,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: l.t('adb.portLabel'),
                    hintText: l.t('adb.portHint'),
                  ),
                ),
                const SizedBox(height: 8),
              ],
            ),
          ],
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            height: 46,
            child: FilledButton.icon(
              onPressed: (_togglingTunnel || !hasPeer)
                  ? null
                  : _toggleAdbTunnel,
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
                  if (remotePort > 0) ...[
                    const SizedBox(height: 4),
                    Text(
                      l.t('adb.negotiatedPort', {'port': '$remotePort'}),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: AppColors.primary,
                      ),
                    ),
                  ],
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
                  const SizedBox(height: 6),
                  Text(
                    l.t('adb.desktopNote'),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: AppColors.onSurfaceVariant,
                    ),
                  ),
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
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.cancel();
    _portTicker?.cancel();
    _adbPort.dispose();
    super.dispose();
  }
}
