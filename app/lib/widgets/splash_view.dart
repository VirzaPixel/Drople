import 'dart:math' as math;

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
  late final AnimationController _orbitController;
  late final AnimationController _rippleController;
  late final AnimationController _pulseController;

  bool _reduceMotion = false;

  static const double _stageSize = 264;
  static const double _trackRadius = 60;
  static const double _markSize = 64;

  @override
  void initState() {
    super.initState();
    _entryController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 460),
    )..forward();
    _orbitController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    )..repeat();
    _rippleController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 520),
    );
    if (widget.stage >= 2) {
      _rippleController.forward(from: 0);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.of(context).disableAnimations;
    if (reduce == _reduceMotion) return;
    _reduceMotion = reduce;
    if (reduce) {
      _orbitController.stop();
    } else if (!_orbitController.isAnimating) {
      _orbitController.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant SplashView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.stage >= 2 && oldWidget.stage < 2) {
      _rippleController.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _entryController.dispose();
    _orbitController.dispose();
    _rippleController.dispose();
    _pulseController.dispose();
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

  double get _progress => switch (widget.stage) {
    0 => 0.34,
    1 => 0.74,
    _ => 1.0,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = context.l10n;
    return Center(
      child: FadeTransition(
        opacity: CurvedAnimation(
          parent: _entryController,
          curve: Curves.easeOutCubic,
        ),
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
                  child: AnimatedBuilder(
                    animation: Listenable.merge([
                      _orbitController,
                      _rippleController,
                      _pulseController,
                    ]),
                    builder: (context, child) {
                      final angle =
                          -math.pi / 2 + 2 * math.pi * _orbitController.value;
                      final ripple = _rippleController.value;
                      final settle = Curves.easeInOutCubic.transform(
                        (ripple / 0.28).clamp(0.0, 1.0),
                      );
                      final radius = _reduceMotion
                          ? 0.0
                          : _trackRadius * (1 - settle);
                      final center = _stageSize / 2;
                      final dx =
                          center + math.cos(angle) * radius - _markSize / 2;
                      final dy =
                          center + math.sin(angle) * radius - _markSize / 2;
                      final pulse = _pulseController.isAnimating
                          ? math.sin(math.pi * _pulseController.value)
                          : 0.0;
                      final scale = 1 + 0.08 * settle + 0.045 * pulse;
                      return Stack(
                        children: [
                          Positioned.fill(
                            child: CustomPaint(
                              painter: _SplashPainter(
                                orbitAngle: angle,
                                orbitRadius: radius,
                                trackRadius: _trackRadius,
                                ripple: ripple,
                                pulse: _pulseController.isAnimating
                                    ? _pulseController.value
                                    : null,
                              ),
                            ),
                          ),
                          Positioned(
                            left: dx,
                            top: dy,
                            child: Transform.scale(scale: scale, child: child),
                          ),
                        ],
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
                          color: AppColors.primary.withValues(alpha: 0.16),
                        ),
                      ),
                      alignment: Alignment.center,
                      child: const BrandMark(size: 52),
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
                  duration: const Duration(milliseconds: 220),
                  switchInCurve: Curves.easeOut,
                  switchOutCurve: Curves.easeIn,
                  transitionBuilder: (child, animation) => FadeTransition(
                    opacity: animation,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0, 0.18),
                        end: Offset.zero,
                      ).animate(animation),
                      child: child,
                    ),
                  ),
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
                width: 136,
                height: 3,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: AppColors.surfaceContainer,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: AnimatedFractionallySizedBox(
                    duration: const Duration(milliseconds: 520),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.centerLeft,
                    widthFactor: _progress,
                    child: DecoratedBox(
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

class _SplashPainter extends CustomPainter {
  const _SplashPainter({
    required this.orbitAngle,
    required this.orbitRadius,
    required this.trackRadius,
    required this.ripple,
    required this.pulse,
  });

  final double orbitAngle;
  final double orbitRadius;
  final double trackRadius;
  final double ripple;
  final double? pulse;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    canvas.drawCircle(
      center,
      trackRadius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = AppColors.primary.withValues(alpha: 0.10),
    );
    canvas.drawCircle(
      center,
      trackRadius * 1.16,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = AppColors.primary.withValues(alpha: 0.05),
    );

    if (orbitRadius > 0.5) {
      const arcSpan = 1.15;
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.rotate(orbitAngle - arcSpan);
      final arcRect = Rect.fromCircle(center: Offset.zero, radius: orbitRadius);
      final arcPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round
        ..shader = SweepGradient(
          colors: [
            AppColors.primary.withValues(alpha: 0),
            AppColors.primary.withValues(alpha: 0.42),
          ],
        ).createShader(arcRect);
      canvas.drawArc(arcRect, 0, arcSpan, false, arcPaint);
      canvas.restore();
    }

    for (var i = 0; i < 3; i++) {
      final p = ((ripple - i * 0.12) / 0.72).clamp(0.0, 1.0);
      if (p <= 0 || p >= 1) continue;
      final e = const Cubic(0, 0, 0.2, 1).transform(p);
      canvas.drawCircle(
        center,
        trackRadius * (1 + e * 1.1),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..color = AppColors.primary.withValues(alpha: 0.30 * (1 - e)),
      );
    }

    final pulseValue = pulse;
    if (pulseValue != null && pulseValue < 1) {
      final e = Curves.easeOutCubic.transform(pulseValue);
      canvas.drawCircle(
        center,
        trackRadius * (1 + e * 0.45),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = AppColors.primary.withValues(alpha: 0.40 * (1 - e)),
      );
    }
  }

  @override
  bool shouldRepaint(_SplashPainter oldDelegate) =>
      oldDelegate.orbitAngle != orbitAngle ||
      oldDelegate.orbitRadius != orbitRadius ||
      oldDelegate.ripple != ripple ||
      oldDelegate.pulse != pulse;
}
