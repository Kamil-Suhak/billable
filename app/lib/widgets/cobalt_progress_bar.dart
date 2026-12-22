import 'package:flutter/material.dart';
import '../theme/cobalt_tokens.dart';

/// Dimensional Monthly Progress bar with cool silver Completed fill blending
/// smoothly into translucent hatched Indigo Planned fill.
class CobaltProgressBar extends StatelessWidget {
  final double completedFraction;
  final double plannedFraction;
  final double height;

  const CobaltProgressBar({
    super.key,
    required this.completedFraction,
    this.plannedFraction = 0,
    this.height = 12,
  });

  @override
  Widget build(BuildContext context) {
    final done = completedFraction.clamp(0.0, 1.0);
    final plan = plannedFraction.clamp(0.0, 1.0 - done);

    return Container(
      height: height,
      decoration: BoxDecoration(
        color: CobaltColors.inset,
        borderRadius: BorderRadius.circular(CobaltRadii.pill),
        border: Border.all(color: CobaltColors.hairlineSubtle),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(CobaltRadii.pill),
        child: CustomPaint(
          painter: _CobaltProgressPainter(done: done, plan: plan),
          size: Size.infinite,
        ),
      ),
    );
  }
}

class _CobaltProgressPainter extends CustomPainter {
  final double done;
  final double plan;

  const _CobaltProgressPainter({required this.done, required this.plan});

  @override
  void paint(Canvas canvas, Size size) {
    final h = size.height;
    final doneW = size.width * done;
    final planW = size.width * plan;

    if (planW > 0) {
      final startX = (doneW - 6).clamp(0.0, size.width);
      final endX = (doneW + planW).clamp(0.0, size.width);
      final planRect = Rect.fromLTRB(startX, 0, endX, h);

      canvas.save();
      canvas.clipRect(planRect);

      // Soft translucent indigo base
      canvas.drawRect(
        planRect,
        Paint()..color = CobaltColors.planned.withValues(alpha: 0.24),
      );

      // Diagonal hatching
      final stripePaint = Paint()
        ..color = CobaltColors.planned.withValues(alpha: 0.50)
        ..strokeWidth = 3;
      for (var x = planRect.left - h; x < planRect.right + h; x += 7) {
        canvas.drawLine(Offset(x, h), Offset(x + h, 0), stripePaint);
      }
      canvas.restore();
    }

    if (doneW > 0) {
      final doneRect = Rect.fromLTWH(0, 0, doneW, h);
      final rr = RRect.fromRectAndCorners(
        doneRect,
        topLeft: Radius.circular(h / 2),
        bottomLeft: Radius.circular(h / 2),
        topRight: Radius.circular(planW > 0 ? h * 0.35 : h / 2),
        bottomRight: Radius.circular(planW > 0 ? h * 0.35 : h / 2),
      );
      canvas.drawRRect(
        rr,
        Paint()
          ..shader = const LinearGradient(
            colors: [
              CobaltColors.completedStart,
              CobaltColors.completedEnd,
            ],
          ).createShader(doneRect),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _CobaltProgressPainter old) =>
      old.done != done || old.plan != plan;
}
