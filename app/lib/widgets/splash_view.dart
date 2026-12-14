import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../theme/app_theme.dart';
import 'ui.dart';

/// Animated Drople splash.
///
/// Three short controllers, never more than one moving the visible content at
/// a time: a one-shot intro (logo + wordmark), a looping indeterminate loading
/// bar, and a one-shot exit fade. The backdrop is a static const widget, and
/// the only per-frame work is a scale/opacity on the small logo and a sliding
/// 3 px bar, each wrapped in its own [RepaintBoundary].
///
/// When [exiting] turns true the splash fades its own content out and then
/// calls [onSettled]; HomeShell swaps to the shell directly with no full-screen
/// crossfade. The backdrop colour matches the app scaffold background, so the
/// final swap is invisible.
class SplashView extends StatefulWidget {
  const SplashView({
    super.key,
    required this.stage,
    this.exiting = false,
    this.onSettled,
  });

  final int stage;

  /// When true the splash plays its short exit fade and stops animating.
  final bool exiting;

  /// Called once the exit fade has completed and a clean frame has been
  /// rendered. HomeShell removes the splash after this.
  final VoidCallback? onSettled;

  @override
  State<SplashView> createState() => _SplashViewState();
}

class _SplashViewState extends State<SplashView>
    with TickerProviderStateMixin {
  static const Duration _introDuration = Duration(milliseconds: 800);
  static const Duration _loadingDelay = Duration(milliseconds: 800);
  static const Duration _loadingCycle = Duration(milliseconds: 1100);
  static const Duration _exitDuration = Duration(milliseconds: 300);

  static const double _stageSize = 264;
  static const double _markSize = 64;
  static const double _barWidth = 136;

  late final AnimationController _intro;
  late final AnimationController _loading;
  late final AnimationController _exit;
  late final Animation<double> _logoScale;
  late final Animation<double> _logoOpacity;
  late final Animation<Offset> _textSlide;
  late final Animation<double> _textOpacity;
  late final Animation<double> _contentOpacity;
  late final Animation<double> _contentScale;

  Timer? _loadingTimer;
  bool _showLoading = false;
  bool _reduceMotion = false;
  bool _firstFrameRendered = false;
  bool _settledNotified = false;

  @override
  void initState() {
    super.initState();
    _intro = AnimationController(vsync: this, duration: _introDuration);
    _loading = AnimationController(vsync: this, duration: _loadingCycle);
    _exit = AnimationController(vsync: this, duration: _exitDuration)
      ..addStatusListener(_onExitStatusChanged);

    _logoScale = Tween<double>(begin: 0.86, end: 1).animate(
      CurvedAnimation(
        parent: _intro,
        curve: const Interval(0, 0.7, curve: Curves.easeOutBack),
      ),
    );
    _logoOpacity = Tween<double>(begin: 0, end: 1).animate(
      CurvedAnimation(
        parent: _intro,
        curve: const Interval(0, 0.5, curve: Curves.easeOut),
      ),
    );
    _textSlide = Tween<Offset>(begin: const Offset(0, 0.12), end: Offset.zero)
        .animate(
          CurvedAnimation(
            parent: _intro,
            curve: const Interval(0.25, 1, curve: Curves.easeOutCubic),
          ),
        );
    _textOpacity = Tween<double>(begin: 0, end: 1).animate(
      CurvedAnimation(
        parent: _intro,
        curve: const Interval(0.2, 0.85, curve: Curves.easeInOut),
      ),
    );
    _contentOpacity = Tween<double>(begin: 1, end: 0).animate(
      CurvedAnimation(parent: _exit, curve: Curves.easeIn),
    );
    _contentScale = Tween<double>(begin: 1, end: 0.97).animate(
      CurvedAnimation(parent: _exit, curve: Curves.easeInOut),
    );

    _loadingTimer = Timer(_loadingDelay, _revealLoading);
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
      _loadingTimer?.cancel();
      _intro.stop();
      _intro.value = 1;
      _loading.stop();
      setState(() => _showLoading = true);
    } else if (!_intro.isAnimating && !_intro.isCompleted) {
      _intro.forward();
    }
  }

  @override
  void didUpdateWidget(covariant SplashView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.exiting && !oldWidget.exiting) {
      _startExit();
    }
  }

  void _onFirstFrame() {
    _firstFrameRendered = true;
    if (!mounted) return;
    if (_reduceMotion) {
      _intro.value = 1;
      return;
    }
    _intro.forward(from: 0);
  }

  void _revealLoading() {
    if (!mounted || _showLoading) return;
    setState(() => _showLoading = true);
    if (!_reduceMotion) _loading.repeat(reverse: true);
  }

  void _startExit() {
    _loadingTimer?.cancel();
    if (_reduceMotion || _exit.isCompleted) {
      _settleAfterFrame();
      return;
    }
    _loading.stop();
    _intro.stop();
    _exit.forward(from: 0);
  }

  void _onExitStatusChanged(AnimationStatus status) {
    if (status == AnimationStatus.completed) {
      _settleAfterFrame();
    }
  }

  void _settleAfterFrame() {
    if (_settledNotified) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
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
    _loadingTimer?.cancel();
    _intro.dispose();
    _loading.dispose();
    _exit
      ..removeStatusListener(_onExitStatusChanged)
      ..dispose();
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
    return Stack(
      fit: StackFit.expand,
      children: [
        const RepaintBoundary(child: _SplashBackground()),
        Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: RepaintBoundary(
              child: FadeTransition(
                opacity: _contentOpacity,
                child: ScaleTransition(
                  scale: _contentScale,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: _stageSize,
                        height: _stageSize,
                        child: Center(
                          child: RepaintBoundary(
                            child: ScaleTransition(
                              scale: _logoScale,
                              child: FadeTransition(
                                opacity: _logoOpacity,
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
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      SlideTransition(
                        position: _textSlide,
                        child: FadeTransition(
                          opacity: _textOpacity,
                          child: Text(
                            'Drople',
                            style: theme.textTheme.headlineMedium?.copyWith(
                              letterSpacing: -0.4,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        height: 20,
                        child: Text(
                          _stepLabel(l),
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: AppColors.onSurfaceVariant,
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),
                      SizedBox(
                        width: _barWidth,
                        height: 3,
                        child: _LoadingBar(
                          animation: _loading,
                          visible: _showLoading,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Static splash backdrop. Kept const so Flutter never repaints it while the
/// intro animation runs.
class _SplashBackground extends StatelessWidget {
  const _SplashBackground();

  @override
  Widget build(BuildContext context) {
    return const DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            AppColors.background,
            AppColors.surface,
            AppColors.surfaceContainerLowest,
          ],
        ),
      ),
      child: SizedBox.expand(),
    );
  }
}

/// Tiny indeterminate progress bar. Only this small subtree repaints per frame.
class _LoadingBar extends StatelessWidget {
  const _LoadingBar({required this.animation, required this.visible});

  final Animation<double> animation;
  final bool visible;

  static const BorderRadius _radius = BorderRadius.all(Radius.circular(2));
  static const double _segmentFactor = 0.4;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: ClipRRect(
        borderRadius: _radius,
        child: Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: AppColors.surfaceContainer),
            if (visible)
              AnimatedBuilder(
                animation: animation,
                builder: (context, child) {
                  return FractionallySizedBox(
                    alignment: Alignment(-1 + 2 * animation.value, 0),
                    widthFactor: _segmentFactor,
                    heightFactor: 1,
                    child: child,
                  );
                },
                child: const DecoratedBox(
                  decoration: BoxDecoration(
                    color: AppColors.primary,
                    borderRadius: _radius,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
