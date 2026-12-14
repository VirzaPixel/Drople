import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../l10n/l10n.dart';
import '../models/file_transfer.dart';
import '../services/background_service.dart';
import '../services/device_profile.dart';
import '../services/drople_core.dart';
import '../services/drople_file.dart';
import '../services/drople_network.dart';
import '../theme/app_theme.dart';
import '../widgets/app_chrome.dart';
import '../widgets/splash_view.dart';
import '../widgets/ui.dart';
import 'backup_screen.dart';
import 'diagnostics_screen.dart';
import 'files_screen.dart';
import 'notes_screen.dart';
import 'peers_screen.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  final DropleCore _core = DropleCore();
  final DropleNetwork _network = DropleNetwork.shared;
  final DropleFile _files = DropleFile();

  int _index = 0;
  bool _ready = false;
  _BootstrapStep _bootstrapStep = _BootstrapStep.core;
  String? _error;
  bool _networkWarning = false;
  bool _splashExiting = false;
  DateTime _splashStartedAt = DateTime.now();
  Completer<void> _splashSettled = Completer<void>();
  Timer? _offerTicker;
  Timer? _backgroundDeadline;
  bool _offerDialogOpen = false;
  final Set<String> _handledOffers = <String>{};
  final List<PendingFileOffer> _offerQueue = <PendingFileOffer>[];
  static const _minimumSplashDuration = Duration(milliseconds: 2200);
  static const _splashSettleTimeout = Duration(milliseconds: 900);
  static const _backgroundSessionLimit = Duration(minutes: 30);

  static const _destinations = [
    _Destination('nav.devices', Icons.radar_outlined, Icons.radar_rounded),
    _Destination('nav.files', Icons.folder_outlined, Icons.folder_rounded),
    _Destination(
      'nav.notes',
      Icons.edit_note_outlined,
      Icons.edit_note_rounded,
    ),
    _Destination(
      'nav.wirelessDebug',
      Icons.wifi_tethering_outlined,
      Icons.wifi_tethering_rounded,
    ),
    _Destination('nav.backup', Icons.cloud_outlined, Icons.cloud_rounded),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Tunda bootstrap sampai frame pertama splash sudah tampil, lalu beri
    // jeda singkat agar intro berjalan tanpa kompetisi dengan init berat.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_bootstrap());
    });
  }

  Future<void> _bootstrap() async {
    _splashSettled = Completer<void>();
    try {
      await Future<void>.delayed(const Duration(milliseconds: 80));
      if (!mounted) return;

      await _core.init();
      if (!mounted) return;
      setState(() => _bootstrapStep = _BootstrapStep.network);

      try {
        final docs = await getApplicationDocumentsDirectory();
        final receive = Directory(
          '${docs.path}${Platform.pathSeparator}Drople',
        );
        if (!await receive.exists()) {
          await receive.create(recursive: true);
        }
        _files.setDefaultReceiveDirectory(receive.path);
      } catch (_) {}

      try {
        await DeviceProfile.instance.load();
        await _network.start(
          name: DeviceProfile.instance.advertised(
            await _network.systemDeviceName(),
          ),
        );
      } catch (e) {
        _networkWarning = true;
      }

      if (!mounted) return;
      await _holdSplashVisible();
      if (!mounted) return;
      setState(() {
        _bootstrapStep = _BootstrapStep.ready;
        _splashExiting = true;
      });

      // Tunggu splash memudarkan kontennya sendiri, lalu ganti layar langsung.
      await _waitForSplashSettle();
      if (!mounted) return;
      setState(() => _ready = true);
      _startOfferWatcher();
    } catch (e) {
      await _holdSplashVisible();
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _bootstrapStep = _BootstrapStep.ready;
        _splashExiting = true;
      });
      // Jalur error juga settle dulu agar konten splash tidak dipotong.
      await _waitForSplashSettle();
      if (!mounted) return;
      setState(() => _ready = true);
    }
  }

  void _handleSplashSettled() {
    if (!_splashSettled.isCompleted) {
      _splashSettled.complete();
    }
  }

  Future<void> _waitForSplashSettle() async {
    final completer = _splashSettled;
    if (completer.isCompleted) return;
    try {
      await completer.future.timeout(_splashSettleTimeout);
    } on TimeoutException {
      // Jangan pernah menahan splash selamanya bila sinyal settle hilang.
    }
  }

  void _startOfferWatcher() {
    _offerTicker ??= Timer.periodic(
      const Duration(seconds: 1),
      (_) => _checkFileOffers(),
    );
  }

  /// Menampilkan permintaan transfer masuk. File tidak akan dikirim sebelum
  /// pengguna di perangkat penerima menyetujuinya.
  Future<void> _checkFileOffers() async {
    if (!mounted || _offerDialogOpen) return;
    final List<PendingFileOffer> offers;
    try {
      offers = _files.pendingOffers();
    } catch (e, st) {
      debugPrint('HomeShell._checkFileOffers gagal: $e\n$st');
      return;
    }
    final activeIds = offers.map((offer) => offer.transferId).toSet();
    _handledOffers.removeWhere((id) => !activeIds.contains(id));
    _offerQueue.removeWhere((offer) => !activeIds.contains(offer.transferId));
    for (final offer in offers) {
      if (_handledOffers.contains(offer.transferId)) continue;
      if (_offerQueue.any((queued) => queued.transferId == offer.transferId)) {
        continue;
      }
      _offerQueue.add(offer);
    }
    if (_offerQueue.isEmpty) return;

    final offer = _offerQueue.removeAt(0);
    _handledOffers.add(offer.transferId);
    _offerDialogOpen = true;
    try {
      final backgroundStarted = await DropleBackgroundService.start();
      if (!backgroundStarted) {
        debugPrint(
          'DropleBackgroundService.start gagal sebelum menerima tawaran file',
        );
      }
      if (!mounted) return;
      final l = context.l10n;
      final device = offer.peerName.trim().isEmpty
          ? l.t('peers.unnamed')
          : offer.peerName.trim();
      final shortCode = offer.peerId.trim();
      final deviceLabel = shortCode.isEmpty
          ? device
          : '$device · ${l.t('files.code', {'code': shortCode})}';
      final fileName = _safeFileName(offer.fileName);
      final fingerprint = offer.fileHash.trim();
      final fingerprintShort = fingerprint.length > 12
          ? fingerprint.substring(0, 12)
          : fingerprint;
      final selfReportedNote = l.isEnglish
          ? 'Sender name is self-reported and not verified.'
          : 'Nama pengirim dilaporkan sendiri dan belum diverifikasi.';
      final accepted = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          icon: const Icon(Icons.download_rounded),
          title: Text(ctx.l10n.t('files.incomingTitle')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                ctx.l10n.t('files.incomingMessage', {
                  'device': deviceLabel,
                  'file': fileName,
                  'size': formatBytes(offer.fileSize),
                }),
              ),
              const SizedBox(height: 10),
              Text(
                fingerprintShort.isEmpty
                    ? selfReportedNote
                    : '${ctx.l10n.t('diagnostics.fingerprint')}: $fingerprintShort',
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(ctx.l10n.t('files.reject')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(ctx.l10n.t('files.accept')),
            ),
          ],
        ),
      );
      var approved = false;
      var rejected = false;
      if (accepted == true) {
        if (await _files.approveOffer(offer.transferId)) {
          approved = true;
        } else {
          _handledOffers.remove(offer.transferId);
        }
      } else if (await _files.rejectOffer(offer.transferId)) {
        rejected = true;
      } else {
        _handledOffers.remove(offer.transferId);
      }
      if (!mounted) return;
      if (approved) {
        _showToast(l.t('files.incomingAccepted'));
      } else if (rejected) {
        _showToast(l.t('files.incomingRejected'));
      } else if (accepted == true) {
        _showToast(
          l.isEnglish ? 'Failed to accept transfer' : 'Gagal menerima transfer',
        );
      } else {
        _showToast(
          l.isEnglish ? 'Failed to reject transfer' : 'Gagal menolak transfer',
        );
      }
    } catch (e, st) {
      debugPrint('HomeShell._checkFileOffers dialog gagal: $e\n$st');
      _handledOffers.remove(offer.transferId);
    } finally {
      _offerDialogOpen = false;
    }
    if (mounted && _offerQueue.isNotEmpty) {
      unawaited(_checkFileOffers());
    }
  }

  String _safeFileName(String raw) {
    final normalized = raw.replaceAll('\\', '/');
    final name = normalized
        .split('/')
        .last
        .replaceAll(RegExp(r'[\x00-\x1f]'), '')
        .trim();
    return name.isEmpty ? 'file' : name;
  }

  void _showToast(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _holdSplashVisible() async {
    final remaining =
        _minimumSplashDuration - DateTime.now().difference(_splashStartedAt);
    if (remaining > Duration.zero) await Future<void>.delayed(remaining);
  }

  Future<void> _selectDestination(int index) async {
    if (index == 4) {
      await showDialog<void>(
        context: context,
        builder: (context) {
          final theme = Theme.of(context);
          final l = context.l10n;
          return AlertDialog(
            icon: Icon(
              Icons.cloud_sync_rounded,
              color: theme.colorScheme.primary,
            ),
            title: Text(l.t('home.backupTitle')),
            content: Text(l.t('home.backupMessage')),
            actions: [
              FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(l.t('home.gotIt')),
              ),
            ],
          );
        },
      );
      return;
    }
    setState(() => _index = index);
  }

  @override
  Widget build(BuildContext context) {
    final Widget child;
    if (!_ready) {
      child = Scaffold(
        key: const ValueKey('splash'),
        backgroundColor: AppColors.background,
        body: SafeArea(
          child: SplashView(
            stage: _bootstrapStep.index,
            exiting: _splashExiting,
            onSettled: _handleSplashSettled,
          ),
        ),
      );
    } else if (_error != null) {
      final l = context.l10n;
      child = Scaffold(
        key: const ValueKey('error'),
        appBar: const AppHeader(),
        body: EmptyState(
          icon: Icons.error_outline_rounded,
          title: l.t('home.coreError'),
          message: _error!,
          action: FilledButton.icon(
            onPressed: () {
              setState(() {
                _error = null;
                _ready = false;
                _splashExiting = false;
                _bootstrapStep = _BootstrapStep.core;
                _splashStartedAt = DateTime.now();
              });
              _bootstrap();
            },
            icon: const Icon(Icons.refresh_rounded),
            label: Text(l.t('home.retry')),
          ),
        ),
      );
    } else {
      final pages = [
        PeersScreen(network: _network, files: _files),
        FilesScreen(files: _files, network: _network),
        NotesScreen(core: _core),
        DiagnosticsScreen(network: _network, embedded: true),
        BackupScreen(),
      ];

      final l = context.l10n;
      child = LayoutBuilder(
        key: const ValueKey('shell'),
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 900;
          final body = Column(
            children: [
              if (_networkWarning) _warningBanner(context),
              Expanded(
                child: IndexedStack(index: _index, children: pages),
              ),
            ],
          );

          if (!wide) {
            return Scaffold(
              appBar: const AppHeader(),
              body: body,
              bottomNavigationBar: AppBottomNav(
                items: [
                  for (final d in _destinations.take(3))
                    NavItemData(
                      d.icon,
                      l.t(d.label),
                      selectedIcon: d.selectedIcon,
                    ),
                ],
                currentIndex: _index <= 2 ? _index : 0,
                onTap: _selectDestination,
              ),
            );
          }

          return Scaffold(
            appBar: const AppHeader(),
            body: Row(
              children: [
                AppSideNav(
                  items: [
                    for (final d in _destinations)
                      NavItemData(
                        d.icon,
                        l.t(d.label),
                        selectedIcon: d.selectedIcon,
                      ),
                  ],
                  currentIndex: _index,
                  onTap: _selectDestination,
                ),
                Expanded(child: body),
              ],
            ),
          );
        },
      );
    }

    return child;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _offerTicker?.cancel();
    _backgroundDeadline?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        unawaited(_handleBackgrounded());
      case AppLifecycleState.resumed:
        unawaited(_handleResumed());
      case AppLifecycleState.inactive:
        break;
    }
  }

  bool _hasActiveTransfer() {
    try {
      return _files.listTransfers().any((transfer) => transfer.isActive);
    } catch (e, st) {
      debugPrint('HomeShell._hasActiveTransfer gagal: $e\n$st');
      return false;
    }
  }

  bool _hasConnectedPeers() {
    try {
      return _network
          .listPeers()
          .any((peer) => peer.connected || peer.connecting);
    } catch (e, st) {
      debugPrint('HomeShell._hasConnectedPeers gagal: $e\n$st');
      return false;
    }
  }

  Future<void> _handleBackgrounded() async {
    try {
      // Sesi latar belakang diperlukan selama ada transfer aktif atau peer
      // yang terhubung/sedang pairing, bukan hanya saat transfer berjalan.
      if (!_hasActiveTransfer() && !_hasConnectedPeers()) {
        _cancelBackgroundDeadline();
        await DropleBackgroundService.stop();
        return;
      }
      final started = await DropleBackgroundService.start();
      if (!started) {
        debugPrint('DropleBackgroundService.start gagal saat app dijeda');
        return;
      }
      _scheduleBackgroundDeadline();
    } catch (e, st) {
      debugPrint('HomeShell._handleBackgrounded gagal: $e\n$st');
    }
  }

  Future<void> _handleResumed() async {
    _cancelBackgroundDeadline();
    // Koneksi tetap hidup di dalam proses saat kembali ke foreground; service
    // hanya dihentikan bila tidak ada transfer yang masih berjalan.
    if (!_hasActiveTransfer()) {
      await DropleBackgroundService.stop();
    }
  }

  void _scheduleBackgroundDeadline() {
    _backgroundDeadline ??= Timer(
      _backgroundSessionLimit,
      () => unawaited(_expireBackgroundSession()),
    );
  }

  void _cancelBackgroundDeadline() {
    _backgroundDeadline?.cancel();
    _backgroundDeadline = null;
  }

  Future<void> _expireBackgroundSession() async {
    _backgroundDeadline = null;
    // Batas 30 menit tercapai: putuskan peer aktif lalu hentikan service agar
    // semantiknya sama dengan deadline Kotlin (disconnect + stop), bukan
    // menyisakan sesi yang hanya hidup sampai proses dibunuh.
    try {
      for (final peer in _network.listPeers()) {
        if (!peer.connected) continue;
        try {
          _network.disconnectPeer(peer.id);
        } catch (e, st) {
          debugPrint('HomeShell.disconnectPeer gagal: $e\n$st');
        }
      }
    } catch (e, st) {
      debugPrint('HomeShell._expireBackgroundSession gagal: $e\n$st');
    }
    await DropleBackgroundService.stop();
  }

  Widget _warningBanner(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: AppColors.amber.withValues(alpha: 0.12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
        child: Row(
          children: [
            const Icon(
              Icons.wifi_off_rounded,
              size: 18,
              color: AppColors.amber,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                context.l10n.t('home.networkWarning'),
                style: theme.textTheme.labelSmall?.copyWith(fontSize: 11.5),
              ),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: () => setState(() => _networkWarning = false),
              icon: const Icon(Icons.close_rounded, size: 16),
            ),
          ],
        ),
      ),
    );
  }
}

enum _BootstrapStep { core, network, ready }

class _Destination {
  const _Destination(this.label, this.icon, this.selectedIcon);

  final String label;
  final IconData icon;
  final IconData selectedIcon;
}
