import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../theme/cobalt_tokens.dart';

enum AmbientTone { standby, office, remote, overtime }

/// Pure helper returning the ambient aurora drift duration based on remaining shift minutes.
Duration ambientFlowDurationFor({
  required bool isClockedIn,
  int? remainingMinutes,
}) {
  if (!isClockedIn) return Duration.zero;
  if (remainingMinutes == null) return const Duration(seconds: 12);
  if (remainingMinutes <= 0) return const Duration(milliseconds: 3200);
  if (remainingMinutes <= 60) return const Duration(seconds: 5);
  if (remainingMinutes <= 120) return const Duration(milliseconds: 7500);
  if (remainingMinutes <= 240) return const Duration(seconds: 11);
  return const Duration(seconds: 16);
}

AmbientTone ambientToneFor({
  required bool isClockedIn,
  required String? location,
  int? remainingMinutes,
}) {
  if (!isClockedIn) return AmbientTone.standby;
  if (remainingMinutes != null && remainingMinutes <= 0) {
    return AmbientTone.overtime;
  }
  return location == 'in-office' ? AmbientTone.office : AmbientTone.remote;
}

/// Full-screen flowing ambient background mirroring the Cobalt mockup.
/// Two soft blurred orbs drift continuously across the entire viewport (never
/// pulsing from the top bezel) at a speed tied to remaining shift time.
class AmbientFlowBackground extends StatefulWidget {
  final AmbientTone tone;
  final Duration flowDuration;
  final Widget child;

  const AmbientFlowBackground({
    super.key,
    required this.tone,
    required this.flowDuration,
    required this.child,
  });

  @override
  State<AmbientFlowBackground> createState() => _AmbientFlowBackgroundState();
}

class _AmbientFlowBackgroundState extends State<AmbientFlowBackground>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: _effectiveDuration(widget.flowDuration),
    );
    if (widget.tone != AmbientTone.standby &&
        widget.flowDuration > Duration.zero) {
      _controller.repeat();
    }
  }

  Duration _effectiveDuration(Duration d) =>
      d > Duration.zero ? d : const Duration(seconds: 16);

  @override
  void didUpdateWidget(covariant AmbientFlowBackground oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextDur = _effectiveDuration(widget.flowDuration);
    if (_controller.duration != nextDur) {
      final current = _controller.value;
      _controller.duration = nextDur;
      if (widget.tone != AmbientTone.standby &&
          widget.flowDuration > Duration.zero) {
        _controller.forward(from: current);
        _controller.repeat();
      }
    }
    if (widget.tone == AmbientTone.standby ||
        widget.flowDuration == Duration.zero) {
      _controller.stop();
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  (Color baseTop, Color baseMid, Color baseBot, Color orbA, Color orbB)
      _palette(AmbientTone tone) {
    switch (tone) {
      case AmbientTone.office:
        return (
          CobaltColors.office.withValues(alpha: 0.08),
          CobaltColors.office.withValues(alpha: 0.03),
          CobaltColors.office.withValues(alpha: 0.08),
          CobaltColors.office.withValues(alpha: 0.30),
          CobaltColors.officeSoft.withValues(alpha: 0.22),
        );
      case AmbientTone.remote:
        return (
          CobaltColors.remote.withValues(alpha: 0.08),
          CobaltColors.remote.withValues(alpha: 0.03),
          CobaltColors.remote.withValues(alpha: 0.08),
          CobaltColors.remote.withValues(alpha: 0.30),
          CobaltColors.remoteSoft.withValues(alpha: 0.22),
        );
      case AmbientTone.overtime:
        return (
          CobaltColors.office.withValues(alpha: 0.11),
          CobaltColors.danger.withValues(alpha: 0.06),
          CobaltColors.danger.withValues(alpha: 0.11),
          CobaltColors.office.withValues(alpha: 0.34),
          CobaltColors.danger.withValues(alpha: 0.26),
        );
      case AmbientTone.standby:
        return (
          CobaltColors.textMuted.withValues(alpha: 0.05),
          CobaltColors.textMuted.withValues(alpha: 0.02),
          CobaltColors.textMuted.withValues(alpha: 0.04),
          CobaltColors.textMuted.withValues(alpha: 0.12),
          CobaltColors.textDim.withValues(alpha: 0.09),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final (top, mid, bot, orbA, orbB) = _palette(widget.tone);

    return ColoredBox(
      color: CobaltColors.canvas,
      child: Stack(
        fit: StackFit.expand,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 650),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [top, mid, bot],
              ),
            ),
          ),
          RepaintBoundary(
            child: AnimatedBuilder(
              animation: _controller,
              builder: (context, _) {
                final t = _controller.value * 2 * math.pi;
                // Smooth multi-axis drift across the full screen height/width
                final ax = math.sin(t) * 0.65;
                final ay = -0.65 + (1 - math.cos(t)) * 0.65;
                final bx = -math.sin(t + 0.9) * 0.62;
                final by = 0.65 - (1 - math.cos(t + 0.9)) * 0.62;

                return CustomPaint(
                  painter: _AmbientOrbsPainter(
                    alignA: Alignment(ax, ay),
                    alignB: Alignment(bx, by),
                    colorA: orbA,
                    colorB: orbB,
                    opacityA: 0.72 + math.sin(t).abs() * 0.20,
                    opacityB: 0.65 + math.cos(t + 0.5).abs() * 0.22,
                  ),
                );
              },
            ),
          ),
          widget.child,
        ],
      ),
    );
  }
}

class _AmbientOrbsPainter extends CustomPainter {
  final Alignment alignA;
  final Alignment alignB;
  final Color colorA;
  final Color colorB;
  final double opacityA;
  final double opacityB;

  const _AmbientOrbsPainter({
    required this.alignA,
    required this.alignB,
    required this.colorA,
    required this.colorB,
    required this.opacityA,
    required this.opacityB,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final radiusA = size.width * 0.85;
    final centerA = alignA.alongSize(size);
    canvas.drawCircle(
      centerA,
      radiusA,
      Paint()
        ..shader = RadialGradient(
          colors: [
            colorA.withValues(alpha: colorA.a * opacityA),
            colorA.withValues(alpha: colorA.a * opacityA * 0.22),
            Colors.transparent,
          ],
          stops: const [0.0, 0.55, 1.0],
        ).createShader(Rect.fromCircle(center: centerA, radius: radiusA)),
    );

    final radiusB = size.width * 0.80;
    final centerB = alignB.alongSize(size);
    canvas.drawCircle(
      centerB,
      radiusB,
      Paint()
        ..shader = RadialGradient(
          colors: [
            colorB.withValues(alpha: colorB.a * opacityB),
            colorB.withValues(alpha: colorB.a * opacityB * 0.22),
            Colors.transparent,
          ],
          stops: const [0.0, 0.55, 1.0],
        ).createShader(Rect.fromCircle(center: centerB, radius: radiusB)),
    );
  }

  @override
  bool shouldRepaint(covariant _AmbientOrbsPainter old) =>
      old.alignA != alignA ||
      old.alignB != alignB ||
      old.colorA != colorA ||
      old.colorB != colorB;
}
