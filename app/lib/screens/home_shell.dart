import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
  DateTime _splashStartedAt = DateTime.now();
  Timer? _offerTicker;
  bool _offerDialogOpen = false;
  final Set<String> _handledOffers = <String>{};
  final List<PendingFileOffer> _offerQueue = <PendingFileOffer>[];
  static const _minimumSplashDuration = Duration(milliseconds: 550);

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
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    try {
      // Beri kesempatan satu frame ter-render sebelum init FFI sinkron berjalan.
      await Future<void>.delayed(const Duration(milliseconds: 16));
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
      setState(() => _bootstrapStep = _BootstrapStep.ready);

      await _holdSplashVisible();
      if (!mounted) return;
      setState(() => _ready = true);
      _startOfferWatcher();
    } catch (e) {
      await _holdSplashVisible();
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _ready = true;
      });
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
    _offerQueue.removeWhere(
      (offer) => !activeIds.contains(offer.transferId),
    );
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
        body: SafeArea(child: _Splash(step: _bootstrapStep)),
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

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 340),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      child: child,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _offerTicker?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      unawaited(_keepTransferAlive());
    }
  }

  Future<void> _keepTransferAlive() async {
    try {
      final transferActive = _files.listTransfers().any(
        (transfer) => transfer.isActive,
      );
      if (!transferActive) return;
      final started = await DropleBackgroundService.start();
      if (!started) {
        debugPrint('DropleBackgroundService.start gagal saat app dijeda');
      }
    } catch (e, st) {
      debugPrint('HomeShell._keepTransferAlive gagal: $e\n$st');
    }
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

class _Splash extends StatefulWidget {
  const _Splash({required this.step});

  final _BootstrapStep step;

  @override
  State<_Splash> createState() => _SplashState();
}

class _SplashState extends State<_Splash> with TickerProviderStateMixin {
  late final AnimationController _pulseController;
  late final Animation<double> _logoScale;
  late final AnimationController _springController;
  Offset _dragOffset = Offset.zero;
  Offset _releaseOffset = Offset.zero;

  static const double _maxPanOffset = 10.0;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    );
    _logoScale = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween(
          begin: 1.0,
          end: 0.93,
        ).chain(CurveTween(curve: Curves.easeOut)),
        weight: 26,
      ),
      TweenSequenceItem(
        tween: Tween(
          begin: 0.93,
          end: 1.04,
        ).chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 42,
      ),
      TweenSequenceItem(
        tween: Tween(
          begin: 1.04,
          end: 1.0,
        ).chain(CurveTween(curve: Curves.easeInOut)),
        weight: 32,
      ),
    ]).animate(_pulseController);

    _springController =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 320),
        )..addListener(() {
          final t = Curves.easeOutBack.transform(_springController.value);
          setState(() {
            _dragOffset = Offset.lerp(_releaseOffset, Offset.zero, t)!;
          });
        });
  }

  @override
  void dispose() {
    _pulseController.dispose();
    _springController.dispose();
    super.dispose();
  }

  void _handleLogoTap() {
    HapticFeedback.selectionClick();
    _pulseController.forward(from: 0);
  }

  void _handlePanStart(DragStartDetails _) {
    _springController.stop();
  }

  void _handlePanUpdate(DragUpdateDetails details) {
    final next = _dragOffset + details.delta * 0.45;
    final distance = next.distance;
    final clamped = distance > _maxPanOffset
        ? next * (_maxPanOffset / distance)
        : next;
    setState(() => _dragOffset = clamped);
  }

  void _handlePanEnd([DragEndDetails? _]) {
    if (_dragOffset == Offset.zero) return;
    _releaseOffset = _dragOffset;
    _springController.forward(from: 0);
  }

  String _stepLabel(L10n l) => switch (widget.step) {
    _BootstrapStep.core => l.t('home.stepCore'),
    _BootstrapStep.network => l.t('home.stepNetwork'),
    _BootstrapStep.ready => l.t('home.stepReady'),
  };

  double get _progress => switch (widget.step) {
    _BootstrapStep.core => 0.34,
    _BootstrapStep.network => 0.74,
    _BootstrapStep.ready => 1.0,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = context.l10n;
    return Center(
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
        builder: (context, progress, child) => Opacity(
          opacity: progress,
          child: Transform.translate(
            offset: Offset(0, 8 * (1 - progress)),
            child: child,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _handleLogoTap,
                onPanStart: _handlePanStart,
                onPanUpdate: _handlePanUpdate,
                onPanEnd: _handlePanEnd,
                onPanCancel: _handlePanEnd,
                child: SizedBox(
                  width: 164,
                  height: 164,
                  child: AnimatedBuilder(
                    animation: _pulseController,
                    builder: (context, child) {
                      final t = _pulseController.value;
                      final isPulsing =
                          _pulseController.isAnimating || (t > 0 && t < 1);
                      final rippleProgress = Curves.easeOutCubic.transform(t);
                      final ringBoost = isPulsing ? (1.0 - t) : 0.0;
                      final tilt = Matrix4.identity()
                        ..setEntry(3, 2, 0.0014)
                        ..rotateX(-_dragOffset.dy * 0.012)
                        ..rotateY(_dragOffset.dx * 0.012);
                      return Stack(
                        alignment: Alignment.center,
                        children: [
                          CustomPaint(
                            size: const Size.square(164),
                            painter: _RadarRingsPainter(
                              rippleProgress: isPulsing ? rippleProgress : null,
                              rippleAlpha: 1.0 - t,
                            ),
                          ),
                          Transform.translate(
                            offset: _dragOffset,
                            child: Transform(
                              alignment: Alignment.center,
                              transform: tilt,
                              child: Container(
                                width: 94,
                                height: 94,
                                decoration: BoxDecoration(
                                  color: AppColors.surfaceContainer.withValues(
                                    alpha: 0.88 + (0.12 * ringBoost),
                                  ),
                                  borderRadius: BorderRadius.circular(28),
                                  border: Border.all(
                                    color: AppColors.primary.withValues(
                                      alpha: 0.24 + (0.48 * ringBoost),
                                    ),
                                  ),
                                ),
                                alignment: Alignment.center,
                                child: Transform.scale(
                                  scale: _logoScale.value,
                                  child: child,
                                ),
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                    child: const BrandMark(size: 72),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Drople',
                style: theme.textTheme.headlineMedium?.copyWith(
                  letterSpacing: -0.4,
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 20,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 200),
                  switchInCurve: Curves.easeOut,
                  switchOutCurve: Curves.easeIn,
                  transitionBuilder: (child, animation) => FadeTransition(
                    opacity: animation,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0, 0.15),
                        end: Offset.zero,
                      ).animate(animation),
                      child: child,
                    ),
                  ),
                  child: Text(
                    _stepLabel(l),
                    key: ValueKey(widget.step),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: AppColors.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Container(
                width: 136,
                height: 3,
                decoration: BoxDecoration(
                  color: AppColors.surfaceContainer,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: AnimatedFractionallySizedBox(
                    duration: const Duration(milliseconds: 240),
                    curve: Curves.easeOutCubic,
                    widthFactor: _progress,
                    child: Container(
                      decoration: BoxDecoration(
                        color: AppColors.primary,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RadarRingsPainter extends CustomPainter {
  const _RadarRingsPainter({this.rippleProgress, this.rippleAlpha = 0});

  final double? rippleProgress;
  final double rippleAlpha;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final innerPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..color = AppColors.primary.withValues(alpha: 0.14);
    final outerPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..color = AppColors.primary.withValues(alpha: 0.07);

    canvas.drawCircle(center, 60, innerPaint);
    canvas.drawCircle(center, 78, outerPaint);

    if (rippleProgress != null) {
      final radius = 48 + (32 * rippleProgress!);
      final ripplePaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = AppColors.primary.withValues(alpha: 0.45 * rippleAlpha);
      canvas.drawCircle(center, radius, ripplePaint);
    }
  }

  @override
  bool shouldRepaint(_RadarRingsPainter oldDelegate) =>
      oldDelegate.rippleProgress != rippleProgress ||
      oldDelegate.rippleAlpha != rippleAlpha;
}

class _Destination {
  const _Destination(this.label, this.icon, this.selectedIcon);

  final String label;
  final IconData icon;
  final IconData selectedIcon;
}
