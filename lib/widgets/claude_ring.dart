import 'dart:math' as math;
import 'package:flutter/material.dart';

class AppColors {
  static const bgDark = Color(0xFF0D1426);
  static const bgNav = Color(0xFF10192E);
  static const cardSurface = Color(0xFF17223B);
  static const cardBorder = Color(0xFF243356);
  static const pillTrack = Color(0xFF1A2540);
  static const creamPill = Color(0xFFF5E6D3);
  static const coral = Color(0xFFF07B59);
  static const coralLight = Color(0xFFF69E7B);
  static const textPrimary = Color(0xFFF3EFEA);
  static const textMuted = Color(0xFF8E9BB5);
  static const ringTrack = Color(0xFF232F4B);
}

class ClaudeStarburstLogo extends StatelessWidget {
  final double size;
  final Color color;

  const ClaudeStarburstLogo({
    super.key,
    this.size = 32,
    this.color = AppColors.coral,
  });

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _StarburstPainter(color: color),
    );
  }
}

class _StarburstPainter extends CustomPainter {
  final Color color;

  _StarburstPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2;
    final paint = Paint()
      ..color = color
      ..strokeWidth = size.width * 0.085
      ..strokeCap = StrokeCap.round;

    const rayCount = 11;
    for (int i = 0; i < rayCount; i++) {
      final angle = (i * 2 * math.pi / rayCount) - math.pi / 2;
      final innerR = radius * 0.22;
      final outerR = i.isEven ? radius * 0.94 : radius * 0.78;
      final p1 = Offset(
        center.dx + innerR * math.cos(angle),
        center.dy + innerR * math.sin(angle),
      );
      final p2 = Offset(
        center.dx + outerR * math.cos(angle),
        center.dy + outerR * math.sin(angle),
      );
      canvas.drawLine(p1, p2, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _StarburstPainter oldDelegate) =>
      oldDelegate.color != color;
}

class CircularLimitRing extends StatelessWidget {
  final double percent; // 0 to 100
  final double size;
  final double strokeWidth;
  final Widget child;

  const CircularLimitRing({
    super.key,
    required this.percent,
    required this.size,
    required this.strokeWidth,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          CustomPaint(
            size: Size.square(size),
            painter: _RingPainter(
              progress: (percent.clamp(0.0, 100.0)) / 100.0,
              strokeWidth: strokeWidth,
            ),
          ),
          child,
        ],
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final double progress;
  final double strokeWidth;

  _RingPainter({
    required this.progress,
    required this.strokeWidth,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.width - strokeWidth) / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);

    final trackPaint = Paint()
      ..color = AppColors.ringTrack
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;

    canvas.drawCircle(center, radius, trackPaint);

    if (progress <= 0) return;

    final sweepAngle = 2 * math.pi * progress;
    final progressPaint = Paint()
      ..shader = const SweepGradient(
        startAngle: -math.pi / 2,
        endAngle: 3 * math.pi / 2,
        colors: [
          AppColors.coralLight,
          AppColors.coral,
          AppColors.coralLight,
        ],
      ).createShader(rect)
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    canvas.drawArc(
      rect,
      -math.pi / 2,
      sweepAngle,
      false,
      progressPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _RingPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.strokeWidth != strokeWidth;
}

class BackgroundBlobsPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    // Top-right soft navy sweep
    final navyBlob = Paint()..color = const Color(0xFF15203A);
    canvas.drawCircle(
      Offset(size.width * 0.96, size.height * 0.02),
      size.width * 0.36,
      navyBlob,
    );

    // Top-right coral accent corner
    final coralBlob = Paint()..color = AppColors.coral;
    canvas.drawCircle(
      Offset(size.width * 1.03, -size.height * 0.01),
      size.width * 0.16,
      coralBlob,
    );

    // Bottom-left subtle coral accent above nav bar
    canvas.drawCircle(
      Offset(-size.width * 0.04, size.height * 0.94),
      size.width * 0.15,
      coralBlob,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
