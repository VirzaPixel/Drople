import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../theme/app_theme.dart';
import 'ui.dart';

/// Animated Drople splash.
///
/// The widget owns two tickers only:
///  * [_ambientController] drives both the rotating arc and the loading bar
///    sweep (one continuous 1600 ms loop).
///  * [_rippleController] drives the one-shot ready ripple, which also fills
///    the loading bar.
///
/// A short intro animation is folded into the painters, so the whole screen is
/// never wrapped in nested [FadeTransition]/[ScaleTransition] layers (which
/// would force a `saveLayer` per frame).
class SplashView extends StatefulWidget {
  const SplashView({
    super.key,
    required this.stage,
    this.exiting = false,
    this.onSettled,
  });

  final int stage;

  /// When true the splash must settle and stop animating even if [stage] is
  /// still below 2 (used by the bootstrap error path).
  final bool exiting;

  /// Called once the ready ripple has fully completed and the resulting clean
  /// frame has been rendered. HomeShell only starts the crossfade after this.
  final VoidCallback? onSettled;

  @override
  State<SplashView> createState() => _SplashViewState();
}

class _SplashViewState extends State<SplashView> with TickerProviderStateMixin {
  static const Duration _entryDuration = Duration(milliseconds: 380);
  static const Duration _ambientDuration = Duration(milliseconds: 1600);
  static const Duration _rippleDuration = Duration(milliseconds: 720);

  static const double _stageSize = 264;
  static const double _markSize = 64;
  static const double _barWidth = 136;

  late final AnimationController _entryController;
  late final AnimationController _ambientController;
  late final AnimationController _rippleController;

  late final Listenable _stageListenable;
  late final Listenable _barListenable;

  bool _reduceMotion = false;
  bool _firstFrameRendered = false;
  bool _settledNotified = false;
  int _settleEpoch = 0;

  bool get _readyStage => widget.stage >= 2;

  @override
  void initState() {
    super.initState();
    _entryController = AnimationController(
      vsync: this,
      duration: _entryDuration,
    );
    _ambientController = AnimationController(
      vsync: this,
      duration: _ambientDuration,
    );
    _rippleController = AnimationController(
      vsync: this,
      duration: _rippleDuration,
    );
    _rippleController.addStatusListener(_onRippleStatusChanged);
    _stageListenable = Listenable.merge([
      _entryController,
      _ambientController,
      _rippleController,
    ]);
    _barListenable = Listenable.merge([
      _entryController,
      _ambientController,
      _rippleController,
    ]);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onFirstFrame());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.of(context).disableAnimations;
    if (reduce == _reduceMotion) return;
    _reduceMotion = reduce;
    if (!_firstFrameRendered) return;
    if (reduce) {
      _entryController.value = 1;
      _ambientController.stop();
      if (_rippleController.isAnimating) {
        _rippleController.value = 1;
      }
      if (_readyStage || widget.exiting) {
        _scheduleSettledAfterFrame();
      }
    } else {
      if (!_readyStage && !widget.exiting) {
        _startAmbient();
      } else if (!_rippleController.isAnimating &&
          _rippleController.value < 1) {
        _rippleController.forward();
      }
    }
  }

  @override
  void didUpdateWidget(covariant SplashView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.stage >= 2 && oldWidget.stage < 2) {
      _settledNotified = false;
      _beginSettle();
    } else if (widget.stage < 2 && oldWidget.stage >= 2) {
      _resetForLoading();
    }
    if (widget.exiting && !oldWidget.exiting) {
      _beginSettle();
    }
  }

  void _onFirstFrame() {
    _firstFrameRendered = true;
    if (!mounted) return;
    if (_reduceMotion) {
      _entryController.value = 1;
      if (_readyStage || widget.exiting) {
        _rippleController.value = 1;
        _scheduleSettledAfterFrame();
      }
      return;
    }
    _entryController.forward(from: 0);
    if (_readyStage || widget.exiting) {
      _beginSettle();
    } else {
      _startAmbient();
    }
  }

  void _startAmbient() {
    if (_reduceMotion) return;
    if (!_ambientController.isAnimating) {
      _ambientController.repeat();
    }
  }

  void _beginSettle() {
    _ambientController.stop();
    if (_reduceMotion) {
      _rippleController.value = 1;
      _scheduleSettledAfterFrame();
      return;
    }
    if (_rippleController.isAnimating) {
      // Already rippling: let it finish instead of restarting mid-animation.
      return;
    }
    if (_rippleController.value >= 1) {
      _scheduleSettledAfterFrame();
      return;
    }
    _rippleController.forward();
  }

  void _resetForLoading() {
    _settleEpoch++;
    _settledNotified = false;
    _rippleController.reset();
    if (!_reduceMotion) {
      _startAmbient();
    }
  }

  void _onRippleStatusChanged(AnimationStatus status) {
    if (status == AnimationStatus.completed) {
      _scheduleSettledAfterFrame();
    }
  }

  void _scheduleSettledAfterFrame() {
    if (_settledNotified) return;
    final epoch = _settleEpoch;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || epoch != _settleEpoch) return;
      _notifySettled();
    });
  }

  void _notifySettled() {
    if (_settledNotified) return;
    _settledNotified = true;
    widget.onSettled?.call();
  }

  @override
  void dispose() {
    _rippleController.removeStatusListener(_onRippleStatusChanged);
    _entryController.dispose();
    _ambientController.dispose();
    _rippleController.dispose();
    super.dispose();
  }

  String _stepLabel(L10n l) => switch (widget.stage) {
    0 => l.t('home.stepCore'),
    1 => l.t('home.stepNetwork'),
    _ => l.t('home.stepReady'),
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = context.l10n;
    final switchDuration = _reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 220);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: _stageSize,
              height: _stageSize,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  RepaintBoundary(
                    child: CustomPaint(
                      painter: _SplashPainter(
                        entry: _entryController,
                        spin: _ambientController,
                        ripple: _rippleController,
                        repaint: _stageListenable,
                      ),
                    ),
                  ),
                  Center(
                    child: RepaintBoundary(
                      child: Container(
                        width: _markSize,
                        height: _markSize,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: AppColors.surfaceContainer.withValues(
                            alpha: 0.72,
                          ),
                          border: Border.all(
                            color: AppColors.primary.withValues(alpha: 0.16),
                          ),
                        ),
                        alignment: Alignment.center,
                        child: const BrandMark(size: 52),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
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
                duration: switchDuration,
                switchInCurve: Curves.easeOut,
                switchOutCurve: Curves.easeIn,
                layoutBuilder: (currentChild, previousChildren) => Stack(
                  alignment: Alignment.center,
                  children: [...previousChildren, ?currentChild],
                ),
                transitionBuilder: (child, animation) =>
                    FadeTransition(opacity: animation, child: child),
                child: Text(
                  _stepLabel(l),
                  key: ValueKey(widget.stage),
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: AppColors.onSurfaceVariant,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 20),
            SizedBox(
              width: _barWidth,
              height: 3,
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _LoadingBarPainter(
                    entry: _entryController,
                    sweep: _ambientController,
                    fill: _rippleController,
                    repaint: _barListenable,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SplashPainter extends CustomPainter {
  _SplashPainter({
    required this.entry,
    required this.spin,
    required this.ripple,
    required Listenable repaint,
  }) : super(repaint: repaint);

  final Animation<double> entry;
  final Animation<double> spin;
  final Animation<double> ripple;

  static const double _radius = 72;
  static const Cubic _rippleCurve = Cubic(0, 0, 0.2, 1);

  final Paint _ringPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1;
  final Paint _arcPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2.4
    ..strokeCap = StrokeCap.round;
  final Paint _tailPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2.4
    ..strokeCap = StrokeCap.round;
  final Paint _headPaint = Paint()..style = PaintingStyle.fill;
  final Paint _ripplePaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.4;

  @override
  void paint(Canvas canvas, Size size) {
    final entryValue = Curves.easeOutCubic.transform(
      entry.value.clamp(0.0, 1.0),
    );
    if (entryValue <= 0) return;

    final center = size.center(Offset.zero);
    final rippleValue = ripple.value;
    final arcFade =
        (1 -
            Curves.easeOutCubic.transform(
              (rippleValue / 0.22).clamp(0.0, 1.0),
            )) *
        entryValue;

    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.scale(0.96 + 0.04 * entryValue);
    canvas.translate(-center.dx, -center.dy);

    _ringPaint.color = AppColors.primary.withValues(alpha: 0.10 * entryValue);
    canvas.drawCircle(center, _radius, _ringPaint);
    _ringPaint.color = AppColors.primary.withValues(alpha: 0.05 * entryValue);
    canvas.drawCircle(center, _radius * 1.2, _ringPaint);

    if (arcFade > 0.01) {
      const span = 1.45;
      const tailSpan = 0.5;
      final spinAngle = -math.pi / 2 + 2 * math.pi * spin.value;
      final rect = Rect.fromCircle(center: center, radius: _radius);

      _arcPaint.color = AppColors.primary.withValues(alpha: 0.38 * arcFade);
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.rotate(spinAngle - span);
      canvas.translate(-center.dx, -center.dy);
      canvas.drawArc(rect, 0, span, false, _arcPaint);
      canvas.restore();

      _tailPaint.color = AppColors.primary.withValues(alpha: 0.8 * arcFade);
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.rotate(spinAngle - tailSpan);
      canvas.translate(-center.dx, -center.dy);
      canvas.drawArc(rect, 0, tailSpan, false, _tailPaint);
      canvas.restore();

      final head =
          center + Offset(math.cos(spinAngle), math.sin(spinAngle)) * _radius;
      _headPaint.color = AppColors.primary.withValues(alpha: 0.9 * arcFade);
      canvas.drawCircle(head, 2.1, _headPaint);
    }

    for (var i = 0; i < 3; i++) {
      final p = ((rippleValue - i * 0.11) / 0.74).clamp(0.0, 1.0);
      if (p <= 0 || p >= 1) continue;
      final e = _rippleCurve.transform(p);
      final fadeIn = (p / 0.06).clamp(0.0, 1.0);
      _ripplePaint.color = AppColors.primary.withValues(
        alpha: 0.30 * (1 - e) * fadeIn * entryValue,
      );
      canvas.drawCircle(center, _radius * (1 + e * 0.78), _ripplePaint);
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(_SplashPainter oldDelegate) =>
      oldDelegate.entry != entry ||
      oldDelegate.spin != spin ||
      oldDelegate.ripple != ripple;
}

class _LoadingBarPainter extends CustomPainter {
  _LoadingBarPainter({
    required this.entry,
    required this.sweep,
    required this.fill,
    required Listenable repaint,
  }) : super(repaint: repaint);

  final Animation<double> entry;
  final Animation<double> sweep;
  final Animation<double> fill;

  final Paint _trackPaint = Paint();
  final Paint _barPaint = Paint();

  @override
  void paint(Canvas canvas, Size size) {
    final entryValue = Curves.easeOutCubic.transform(
      entry.value.clamp(0.0, 1.0),
    );
    if (entryValue <= 0) return;

    final radius = Radius.circular(size.height / 2);
    final track = RRect.fromRectAndRadius(Offset.zero & size, radius);
    _trackPaint.color = AppColors.surfaceContainer.withValues(
      alpha: entryValue,
    );
    canvas.drawRRect(track, _trackPaint);

    final fillValue = fill.value;
    const segmentFactor = 0.36;
    final easedSweep = Curves.easeInOut.transform(sweep.value);
    final segmentWidth = lerpDouble(
      size.width * segmentFactor,
      size.width,
      fillValue,
    )!;
    final sweepLeft = lerpDouble(
      -size.width * segmentFactor,
      size.width,
      easedSweep,
    )!;
    final left = lerpDouble(sweepLeft * (1 - fillValue), 0, fillValue)!;
    final barRect = Rect.fromLTWH(left, 0, segmentWidth, size.height);
    _barPaint.color = AppColors.primary.withValues(alpha: entryValue);
    canvas.drawRRect(RRect.fromRectAndRadius(barRect, radius), _barPaint);
  }

  @override
  bool shouldRepaint(_LoadingBarPainter oldDelegate) =>
      oldDelegate.entry != entry ||
      oldDelegate.sweep != sweep ||
      oldDelegate.fill != fill;
}
