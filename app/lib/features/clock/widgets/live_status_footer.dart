import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

/// Compact live telemetry line shown beneath the primary clock controls:
/// subtle live pulse dot and active location when clocked in, plus sync timestamp.
class LiveStatusFooter extends StatefulWidget {
  final bool isClockedIn;
  final String? activeLocationLabel;
  final String? paceStatus;
  final DateTime serverTime;
  final bool enableAnimation;

  const LiveStatusFooter({
    super.key,
    required this.isClockedIn,
    this.activeLocationLabel,
    this.paceStatus,
    required this.serverTime,
    this.enableAnimation = true,
  });

  @override
  State<LiveStatusFooter> createState() => _LiveStatusFooterState();
}

class _LiveStatusFooterState extends State<LiveStatusFooter>
    with SingleTickerProviderStateMixin {
  AnimationController? _pulseController;

  bool get _shouldAnimate => widget.enableAnimation && widget.isClockedIn;

  @override
  void initState() {
    super.initState();
    if (_shouldAnimate) {
      _startPulse();
    }
  }

  void _startPulse() {
    _pulseController ??= AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    );
    if (!_pulseController!.isAnimating) {
      _pulseController!.repeat(reverse: true);
    }
  }

  void _stopPulse() {
    _pulseController?.stop();
    _pulseController?.dispose();
    _pulseController = null;
  }

  @override
  void didUpdateWidget(covariant LiveStatusFooter oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_shouldAnimate) {
      _startPulse();
    } else {
      _stopPulse();
    }
  }

  @override
  void dispose() {
    _pulseController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final timeStr = DateFormat('HH:mm').format(widget.serverTime.toLocal());
    final dotColor = widget.paceStatus == 'overtime'
        ? const Color(0xFFF59E0B)
        : const Color(0xFF10B981);
    final location = widget.isClockedIn ? widget.activeLocationLabel : null;

    Widget? liveDot;
    if (widget.isClockedIn) {
      Widget dot = Container(
        width: 6,
        height: 6,
        decoration: BoxDecoration(
          color: dotColor,
          shape: BoxShape.circle,
        ),
      );
      if (_pulseController != null) {
        dot = AnimatedBuilder(
          animation: _pulseController!,
          builder: (_, child) {
            final opacity = 0.5 + 0.5 * _pulseController!.value;
            return Opacity(opacity: opacity, child: child);
          },
          child: dot,
        );
      }
      liveDot = dot;
    }

    return Center(
      child: Wrap(
        key: const Key('live_status_footer'),
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 4,
        children: [
          if (liveDot != null) liveDot,
          if (location != null) ...[
            Text(
              location,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Color(0xFFCBD5E1),
              ),
            ),
            const Text(
              '·',
              style: TextStyle(
                fontSize: 12,
                color: Color(0xFF94A3B8),
              ),
            ),
          ],
          Text(
            'Synced $timeStr',
            style: const TextStyle(
              fontSize: 12,
              fontFeatures: [FontFeature.tabularFigures()],
              color: Color(0xFF94A3B8),
            ),
          ),
        ],
      ),
    );
  }
}
