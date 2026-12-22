import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../theme/cobalt_tokens.dart';

/// Dark checkerboard signature preview box matching the Cobalt Contracts screen.
/// Renders actual PNG bytes when available, or a subtle cursive placeholder vector.
class SignaturePreview extends StatelessWidget {
  final Uint8List? pngBytes;
  final double height;

  const SignaturePreview({
    super.key,
    this.pngBytes,
    this.height = 64,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: height,
      width: double.infinity,
      decoration: BoxDecoration(
        color: CobaltColors.elevated,
        borderRadius: BorderRadius.circular(CobaltRadii.md),
        border: Border.all(color: CobaltColors.hairline),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(CobaltRadii.md),
        child: CustomPaint(
          painter: _CheckerboardPainter(),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
              child: pngBytes != null && pngBytes!.isNotEmpty
                  ? Image.memory(
                      pngBytes!,
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => _PlaceholderStroke(),
                    )
                  : _PlaceholderStroke(),
            ),
          ),
        ),
      ),
    );
  }
}

class _CheckerboardPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    const cell = 8.0;
    final lightPaint = Paint()..color = Colors.white.withValues(alpha: 0.045);
    for (var y = 0.0; y < size.height; y += cell) {
      for (var x = 0.0; x < size.width; x += cell) {
        final odd = ((x / cell).floor() + (y / cell).floor()).isOdd;
        if (odd) {
          canvas.drawRect(Rect.fromLTWH(x, y, cell, cell), lightPaint);
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _PlaceholderStroke extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      width: 200,
      height: 36,
      child: CustomPaint(painter: _SignatureStrokePainter()),
    );
  }
}

class _SignatureStrokePainter extends CustomPainter {
  const _SignatureStrokePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 220.0;
    final sy = size.height / 56.0;
    canvas.save();
    canvas.scale(sx, sy);

    final mainStroke = Paint()
      ..color = CobaltColors.textPrimary.withValues(alpha: 0.85)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final path = Path()
      ..moveTo(16, 40)
      ..cubicTo(24, 14, 34, 8, 30, 34)
      ..cubicTo(28, 45, 42, 22, 52, 18)
      ..cubicTo(48, 34, 54, 38, 66, 28)
      ..cubicTo(72, 22, 74, 36, 86, 28)
      ..cubicTo(96, 20, 102, 12, 104, 32)
      ..cubicTo(106, 38, 120, 26, 128, 31)
      ..cubicTo(140, 37, 152, 24, 166, 29)
      ..cubicTo(178, 33, 192, 26, 206, 23);
    canvas.drawPath(path, mainStroke);

    final underStroke = Paint()
      ..color = CobaltColors.textPrimary.withValues(alpha: 0.55)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;
    final underline = Path()
      ..moveTo(22, 44)
      ..cubicTo(64, 41, 122, 39, 186, 38);
    canvas.drawPath(underline, underStroke);

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
