import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Latar obrolan bergaya WhatsApp: pola doodle tipis yang diulang.
class ChatDoodleBackground extends StatelessWidget {
  const ChatDoodleBackground({super.key});

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: CustomPaint(
        painter: _DoodlePainter(
          base: AppColors.background,
          ink: AppColors.onSurfaceVariant.withValues(alpha: 0.13),
          accent: AppColors.primary.withValues(alpha: 0.11),
        ),
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _DoodlePainter extends CustomPainter {
  _DoodlePainter({
    required this.base,
    required this.ink,
    required this.accent,
  });

  final Color base;
  final Color ink;
  final Color accent;

  static const double _tile = 64;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = base);

    final rows = (size.height / _tile).ceil() + 1;
    final cols = (size.width / _tile).ceil() + 1;
    for (var row = 0; row < rows; row++) {
      for (var col = 0; col < cols; col++) {
        final seed = (row * 7919 + col * 104729) & 0x7fffffff;
        final kind = seed % 16;
        final color = kind % 4 == 0 ? accent : ink;
        final paint = Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..isAntiAlias = true;
        final fill = Paint()
          ..color = color
          ..style = PaintingStyle.fill
          ..isAntiAlias = true;

        final stagger = row.isOdd ? _tile * 0.35 : 0.0;
        final dx =
            col * _tile + stagger + _rand(seed + 1) * _tile * 0.5 + _tile * 0.15;
        final dy =
            row * _tile + _rand(seed + 2) * _tile * 0.5 + _tile * 0.15;
        final angle = (_rand(seed + 3) - 0.5) * 0.9;
        final scale = 0.72 + _rand(seed + 4) * 0.42;

        canvas.save();
        canvas.translate(dx, dy);
        canvas.rotate(angle);
        canvas.scale(scale);
        _drawDoodle(canvas, kind, paint, fill);
        canvas.restore();
      }
    }
  }

  void _drawDoodle(Canvas canvas, int kind, Paint paint, Paint fill) {
    switch (kind) {
      case 0:
        _heart(canvas, paint);
      case 1:
        _star(canvas, paint);
      case 2:
        _musicNote(canvas, paint, fill);
      case 3:
        _coffee(canvas, paint);
      case 4:
        _paperPlane(canvas, paint);
      case 5:
        _clock(canvas, paint);
      case 6:
        _flower(canvas, paint);
      case 7:
        _smiley(canvas, paint, fill);
      case 8:
        _camera(canvas, paint);
      case 9:
        _cloud(canvas, paint);
      case 10:
        _chatBubble(canvas, paint);
      case 11:
        _lightning(canvas, paint);
      case 12:
        _moon(canvas, paint);
      case 13:
        _leaf(canvas, paint);
      case 14:
        _headphones(canvas, paint);
      default:
        _sparkle(canvas, paint);
    }
  }

  void _heart(Canvas canvas, Paint paint) {
    final path = Path()
      ..moveTo(0, 7)
      ..cubicTo(-13, -2, -8, -13, 0, -6)
      ..cubicTo(8, -13, 13, -2, 0, 7)
      ..close();
    canvas.drawPath(path, paint);
  }

  void _star(Canvas canvas, Paint paint) {
    final path = Path();
    for (var i = 0; i < 10; i++) {
      final radius = i.isEven ? 9.0 : 4.0;
      final angle = -math.pi / 2 + i * math.pi / 5;
      final point = Offset(
        math.cos(angle) * radius,
        math.sin(angle) * radius,
      );
      if (i == 0) {
        path.moveTo(point.dx, point.dy);
      } else {
        path.lineTo(point.dx, point.dy);
      }
    }
    path.close();
    canvas.drawPath(path, paint);
  }

  void _musicNote(Canvas canvas, Paint paint, Paint fill) {
    canvas.drawCircle(const Offset(-4, 6), 3, paint);
    canvas.drawLine(const Offset(-1, 6), const Offset(-1, -9), paint);
    canvas.drawLine(const Offset(-1, -9), const Offset(7, -6), paint);
    canvas.drawLine(const Offset(7, -6), const Offset(7, -1), paint);
    canvas.drawCircle(const Offset(4, -1), 3, paint);
  }

  void _coffee(Canvas canvas, Paint paint) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(-7, -2, 12, 10),
        const Radius.circular(2.5),
      ),
      paint,
    );
    canvas.drawArc(
      Rect.fromCircle(center: const Offset(6, 2), radius: 3.5),
      -math.pi / 2,
      math.pi,
      false,
      paint,
    );
    canvas.drawLine(const Offset(-3, -5), const Offset(-3, -9), paint);
    canvas.drawLine(const Offset(1, -5), const Offset(1, -8), paint);
  }

  void _paperPlane(Canvas canvas, Paint paint) {
    final path = Path()
      ..moveTo(-9, 1)
      ..lineTo(9, -6)
      ..lineTo(2, 8)
      ..lineTo(-1, 2)
      ..close();
    canvas.drawPath(path, paint);
    canvas.drawLine(const Offset(-1, 2), const Offset(9, -6), paint);
  }

  void _clock(Canvas canvas, Paint paint) {
    canvas.drawCircle(Offset.zero, 8, paint);
    canvas.drawLine(Offset.zero, const Offset(0, -5), paint);
    canvas.drawLine(Offset.zero, const Offset(4, 1), paint);
  }

  void _flower(Canvas canvas, Paint paint) {
    for (var i = 0; i < 5; i++) {
      final angle = i * math.pi * 2 / 5;
      canvas.drawCircle(
        Offset(math.cos(angle) * 5, math.sin(angle) * 5),
        3.2,
        paint,
      );
    }
    canvas.drawCircle(Offset.zero, 2, paint);
  }

  void _smiley(Canvas canvas, Paint paint, Paint fill) {
    canvas.drawCircle(Offset.zero, 8, paint);
    canvas.drawCircle(const Offset(-3, -2), 1.1, fill);
    canvas.drawCircle(const Offset(3, -2), 1.1, fill);
    canvas.drawArc(
      Rect.fromCircle(center: const Offset(0, 1), radius: 4.5),
      0.35,
      math.pi - 0.7,
      false,
      paint,
    );
  }

  void _camera(Canvas canvas, Paint paint) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(-9, -5, 18, 12),
        const Radius.circular(2.5),
      ),
      paint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(-3, -8, 6, 3),
        const Radius.circular(1),
      ),
      paint,
    );
    canvas.drawCircle(Offset.zero, 3.4, paint);
  }

  void _cloud(Canvas canvas, Paint paint) {
    final path = Path()
      ..moveTo(-9, 4)
      ..cubicTo(-12, 4, -13, -1, -9, -2)
      ..cubicTo(-9, -8, 0, -9, 2, -4)
      ..cubicTo(8, -6, 11, 0, 7, 3)
      ..cubicTo(6, 5, 4, 5, 3, 4)
      ..close();
    canvas.drawPath(path, paint);
  }

  void _sparkle(Canvas canvas, Paint paint) {
    canvas.drawLine(const Offset(0, -9), const Offset(0, 9), paint);
    canvas.drawLine(const Offset(-9, 0), const Offset(9, 0), paint);
    canvas.drawLine(const Offset(-4, -4), const Offset(4, 4), paint);
    canvas.drawLine(const Offset(4, -4), const Offset(-4, 4), paint);
  }

  void _chatBubble(Canvas canvas, Paint paint) {
    final path = Path()
      ..moveTo(-7, -6)
      ..lineTo(7, -6)
      ..quadraticBezierTo(9, -6, 9, -4)
      ..lineTo(9, 3)
      ..quadraticBezierTo(9, 5, 7, 5)
      ..lineTo(-2, 5)
      ..lineTo(-6, 9)
      ..lineTo(-5, 5)
      ..lineTo(-7, 5)
      ..quadraticBezierTo(-9, 5, -9, 3)
      ..lineTo(-9, -4)
      ..quadraticBezierTo(-9, -6, -7, -6)
      ..close();
    canvas.drawPath(path, paint);
  }

  void _lightning(Canvas canvas, Paint paint) {
    final path = Path()
      ..moveTo(2, -9)
      ..lineTo(-5, 1)
      ..lineTo(0, 1)
      ..lineTo(-2, 9)
      ..lineTo(5, -1)
      ..lineTo(0, -1)
      ..close();
    canvas.drawPath(path, paint);
  }

  void _moon(Canvas canvas, Paint paint) {
    final path = Path()
      ..moveTo(2, -8)
      ..cubicTo(-6, -8, -8, 2, -2, 7)
      ..cubicTo(2, 9, 6, 8, 8, 5)
      ..cubicTo(2, 6, -2, 1, 2, -8)
      ..close();
    canvas.drawPath(path, paint);
  }

  void _leaf(Canvas canvas, Paint paint) {
    final path = Path()
      ..moveTo(-7, 6)
      ..cubicTo(-8, -4, 0, -9, 8, -7)
      ..cubicTo(8, 2, 2, 8, -7, 6)
      ..close();
    canvas.drawPath(path, paint);
    canvas.drawLine(const Offset(-7, 6), const Offset(3, -3), paint);
  }

  void _headphones(Canvas canvas, Paint paint) {
    canvas.drawArc(
      Rect.fromCircle(center: const Offset(0, 1), radius: 7.5),
      math.pi,
      math.pi,
      false,
      paint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(-9, 1, 3.5, 6),
        const Radius.circular(1.5),
      ),
      paint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(5.5, 1, 3.5, 6),
        const Radius.circular(1.5),
      ),
      paint,
    );
  }

  static double _rand(int seed) {
    final value = math.sin(seed * 12.9898) * 43758.5453;
    return value - value.floorToDouble();
  }

  @override
  bool shouldRepaint(covariant _DoodlePainter oldDelegate) {
    return oldDelegate.base != base ||
        oldDelegate.ink != ink ||
        oldDelegate.accent != accent;
  }
}
