import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../theme/cobalt_tokens.dart';

/// Vector-crisp Billable chronometer monogram matching `assets/brand/billable_logo.svg`
/// with the asymmetric amber dot at `(194.3, 345.6)` on a `512x512` dial.
class BillableLogo extends StatelessWidget {
  final double size;

  const BillableLogo({super.key, this.size = 28});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _BillableLogoPainter()),
    );
  }
}

class _BillableLogoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 512.0;
    canvas.save();
    canvas.scale(s, size.height / 512.0);

    // Outer dial
    canvas.drawCircle(
      const Offset(256, 256),
      236,
      Paint()..color = CobaltColors.logoDial,
    );
    // Subtle inner bezel ring
    canvas.drawCircle(
      const Offset(256, 256),
      218,
      Paint()
        ..color = CobaltColors.logoRing
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4,
    );

    // 5 right-side chronometer ticks
    final tickPaint = Paint()
      ..color = CobaltColors.logoTick.withValues(alpha: 0.75)
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round;
    const ticks = [
      (Offset(256.0, 38.0), Offset(256.0, 64.0)),
      (Offset(365.0, 67.2), Offset(352.0, 89.5)),
      (Offset(444.8, 147.0), Offset(422.5, 160.0)),
      (Offset(474.0, 256.0), Offset(448.0, 256.0)),
      (Offset(444.8, 365.0), Offset(422.5, 352.0)),
    ];
    for (final (a, b) in ticks) {
      canvas.drawLine(a, b, tickPaint);
    }

    // White stem
    canvas.drawRect(
      const Rect.fromLTWH(161, 124, 34, 170),
      Paint()..color = CobaltColors.logoStem,
    );

    // Emerald open arc: from (178, 294) around clockwise to (212.6, 364.9), r=90
    // Center of circle passing through (178, 294) and (212.6, 364.9) with r=90 (large arc sweep)
    final arcPath = Path()
      ..moveTo(178.0, 294.0)
      ..arcToPoint(
        const Offset(212.6, 364.9),
        radius: const Radius.circular(90),
        largeArc: true,
        clockwise: true,
      );
    canvas.drawPath(
      arcPath,
      Paint()
        ..color = CobaltColors.remote
        ..style = PaintingStyle.stroke
        ..strokeWidth = 34
        ..strokeCap = StrokeCap.butt,
    );

    // Asymmetric amber cursor dot
    canvas.drawCircle(
      const Offset(194.3, 345.6),
      16,
      Paint()..color = CobaltColors.office,
    );

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Pure helper retained for checking geometry bounds in widget tests.
double billableLogoAspect() => math.min(1.0, 1.0);
