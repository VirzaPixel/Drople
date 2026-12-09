import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/l10n.dart';
import '../theme/app_theme.dart';
import 'ui.dart';

class SplashView extends StatefulWidget {
  const SplashView({super.key, required this.stage});

  final int stage;

  @override
  State<SplashView> createState() => _SplashViewState();
}

class _SplashViewState extends State<SplashView> with TickerProviderStateMixin {
  late final AnimationController _entryController;
  late final AnimationController _spinController;
  late final AnimationController _rippleController;
  late final AnimationController _pulseController;
  late final AnimationController _barController;
  late final AnimationController _fillController;

  late final Listenable _stageListenable;
  late final Listenable _barListenable;
  late final Listenable _markListenable;

  bool _reduceMotion = false;

  static const double _stageSize = 264;
  static const double _markSize = 64;
  static const double _barWidth = 136;

  @override
  void initState() {
    super.initState();
    _entryController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    )..forward();
    _spinController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    )..repeat();
    _rippleController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 950),
    );
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 520),
    );
    _barController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat();
    _fillController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    );
    _stageListenable = Listenable.merge([
      _spinController,
      _rippleController,
      _pulseController,
    ]);
    _barListenable = Listenable.merge([_barController, _fillController]);
    _markListenable = Listenable.merge([_rippleController, _pulseController]);
    if (widget.stage >= 2) {
      _startRipple();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.of(context).disableAnimations;
    if (reduce == _reduceMotion) return;
    _reduceMotion = reduce;
    if (reduce) {
      _spinController.stop();
      _barController.stop();
    } else {
      if (!_spinController.isAnimating && widget.stage < 2) {
        _spinController.repeat();
      }
      if (!_barController.isAnimating && widget.stage < 2) {
        _barController.repeat();
      }
    }
  }

  @override
  void didUpdateWidget(covariant SplashView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.stage >= 2 && oldWidget.stage < 2) {
      _startRipple();
    } else if (widget.stage < 2 && oldWidget.stage >= 2) {
      _resetProgress();
    }
  }

  void _startRipple() {
    _spinController.stop();
    _barController.stop();
    _fillController.forward(from: 0);
    _rippleController.forward(from: 0);
  }

  void _resetProgress() {
    _rippleController.reset();
    _fillController.value = 0;
    if (!_reduceMotion) {
      _spinController.repeat();
      _barController.repeat();
    }
  }

  @override
  void dispose() {
    _entryController.dispose();
    _spinController.dispose();
    _rippleController.dispose();
    _pulseController.dispose();
    _barController.dispose();
    _fillController.dispose();
    super.dispose();
  }

  void _handleTap() {
    HapticFeedback.selectionClick();
    if (!_reduceMotion) {
      _pulseController.forward(from: 0);
    }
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
    final entry = CurvedAnimation(
      parent: _entryController,
      curve: Curves.easeOutCubic,
    );
    return Center(
      child: FadeTransition(
        opacity: entry,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.98, end: 1).animate(entry),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _handleTap,
                  child: SizedBox(
                    width: _stageSize,
                    height: _stageSize,
                    child: RepaintBoundary(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          CustomPaint(
                            painter: _SplashPainter(
                              stage: widget.stage,
                              spin: _spinController,
                              ripple: _rippleController,
                              pulse: _pulseController,
                              repaint: _stageListenable,
                            ),
                          ),
                          Center(
                            child: AnimatedBuilder(
                              animation: _markListenable,
                              builder: (context, child) {
                                final rippleValue = _rippleController.value;
                                final settle = Curves.easeInOutCubic.transform(
                                  (rippleValue / 0.3).clamp(0.0, 1.0),
                                );
                                final pulse = _pulseController.isAnimating
                                    ? math.sin(
                                        math.pi * _pulseController.value,
                                      )
                                    : 0.0;
                                return Transform.scale(
                                  scale: 1 + 0.05 * settle + 0.035 * pulse,
                                  child: child,
                                );
                              },
                              child: Container(
                                width: _markSize,
                                height: _markSize,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: AppColors.surfaceContainer.withValues(
                                    alpha: 0.72,
                                  ),
                                  border: Border.all(
                                    color: AppColors.primary.withValues(
                                      alpha: 0.16,
                                    ),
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
                    duration: const Duration(milliseconds: 240),
                    switchInCurve: Curves.easeOut,
                    switchOutCurve: Curves.easeIn,
                    transitionBuilder: (child, animation) =>
                        FadeTransition(opacity: animation, child: child),
                    child: Text(
                      _stepLabel(l),
                      key: ValueKey(widget.stage),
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
                        sweep: _barController,
                        fill: _fillController,
                        repaint: _barListenable,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SplashPainter extends CustomPainter {
  _SplashPainter({
    required this.stage,
    required this.spin,
    required this.ripple,
    required this.pulse,
    required Listenable repaint,
  }) : super(repaint: repaint);

  final int stage;
  final Animation<double> spin;
  final Animation<double> ripple;
  final Animation<double> pulse;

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
  final Paint _pulsePaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.2;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final rippleValue = ripple.value;
    final arcFade =
        1 -
        Curves.easeOutCubic.transform(
          (rippleValue / 0.22).clamp(0.0, 1.0),
        );

    _ringPaint.color = AppColors.primary.withValues(alpha: 0.10);
    canvas.drawCircle(center, _radius, _ringPaint);
    _ringPaint.color = AppColors.primary.withValues(alpha: 0.05);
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
        alpha: 0.30 * (1 - e) * fadeIn,
      );
      canvas.drawCircle(center, _radius * (1 + e * 0.78), _ripplePaint);
    }

    if (pulse.isAnimating) {
      final e = Curves.easeOutCubic.transform(pulse.value);
      _pulsePaint.color = AppColors.primary.withValues(alpha: 0.40 * (1 - e));
      canvas.drawCircle(center, _radius * (1 + e * 0.32), _pulsePaint);
    }
  }

  @override
  bool shouldRepaint(_SplashPainter oldDelegate) =>
      oldDelegate.stage != stage ||
      oldDelegate.spin != spin ||
      oldDelegate.ripple != ripple ||
      oldDelegate.pulse != pulse;
}

class _LoadingBarPainter extends CustomPainter {
  _LoadingBarPainter({
    required this.sweep,
    required this.fill,
    required Listenable repaint,
  }) : super(repaint: repaint);

  final Animation<double> sweep;
  final Animation<double> fill;

  final Paint _trackPaint = Paint();
  final Paint _barPaint = Paint();

  @override
  void paint(Canvas canvas, Size size) {
    final radius = Radius.circular(size.height / 2);
    final track = RRect.fromRectAndRadius(Offset.zero & size, radius);
    _trackPaint.color = AppColors.surfaceContainer;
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
    _barPaint.color = AppColors.primary;
    canvas.drawRRect(
      RRect.fromRectAndRadius(barRect, radius),
      _barPaint,
    );
  }

  @override
  bool shouldRepaint(_LoadingBarPainter oldDelegate) =>
      oldDelegate.sweep != sweep || oldDelegate.fill != fill;
}
