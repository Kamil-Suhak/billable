import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/formatters.dart';
import '../../theme/cobalt_theme.dart';
import '../../theme/cobalt_tokens.dart';
import '../../widgets/cobalt_card.dart';
import '../../widgets/sub_page_header.dart';
import 'shift_stats.dart';
import 'shifts_notifier.dart';

/// Full-screen Stats & Patterns view pushed from the Shifts tab.
/// Hosts KPI strip, Location Split donut, Weekly Rhythm, Typical Window range bars,
/// and 12-Week Activity Heatmap.
class StatsScreen extends ConsumerWidget {
  final VoidCallback onBack;

  const StatsScreen({
    super.key,
    required this.onBack,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shiftsAsync = ref.watch(shiftsProvider);
    final shifts = shiftsAsync.value ?? const [];
    final stats = computeShiftStats(shifts);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      children: [
        SubPageHeader(
          backLabel: 'Shifts',
          title: 'Stats',
          onBack: onBack,
          trailing: Text(
            '90 days',
            style: CobaltText.mono(size: 11, color: CobaltColors.textMuted),
          ),
        ),
        const SizedBox(height: 12),

        // KPI strip
        Row(
          children: [
            Expanded(
              child: _KpiTile(
                label: 'Avg Shift',
                value: stats.totalShifts > 0
                    ? CobaltFormat.formatHoursMinutes(stats.avgShiftMinutes)
                    : '—',
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _KpiTile(
                label: 'Avg Start',
                value: stats.totalShifts > 0
                    ? CobaltFormat.formatMinutesOfDay(
                        stats.avgStartMinutesOfDay,
                      )
                    : '—',
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _KpiTile(
                label: 'Peak Day',
                value: stats.peakDayLabel,
                valueColor: CobaltColors.officeSoft,
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),

        // Location Split Donut
        CobaltCard(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              SizedBox(
                width: 64,
                height: 64,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    CustomPaint(
                      size: const Size(64, 64),
                      painter: _DonutPainter(
                        officeFraction: stats.officePercent / 100.0,
                        remoteFraction: stats.remotePercent / 100.0,
                      ),
                    ),
                    Text(
                      '${stats.totalShifts}',
                      style: CobaltText.mono(
                        size: 12,
                        weight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Flexible(
                          child: Text(
                            'LOCATION SPLIT',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: CobaltText.eyebrow(),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          flex: 0,
                          child: Text(
                            'Streak ${stats.longestStreakDays}d',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: CobaltText.mono(
                              size: 11,
                              color: CobaltColors.textMuted,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(CobaltRadii.pill),
                      child: SizedBox(
                        height: 8,
                        child: Row(
                          children: [
                            if (stats.officePercent > 0)
                              Expanded(
                                flex: stats.officePercent,
                                child: Container(color: CobaltColors.office),
                              ),
                            if (stats.remotePercent > 0)
                              Expanded(
                                flex: stats.remotePercent,
                                child: Container(color: CobaltColors.remote),
                              ),
                            if (stats.totalShifts == 0)
                              Expanded(
                                child: Container(color: CobaltColors.inset),
                              ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _LegendDot(
                          color: CobaltColors.office,
                          label: '${stats.officePercent}% Office',
                          textColor: CobaltColors.officeText,
                        ),
                        _LegendDot(
                          color: CobaltColors.remote,
                          label: '${stats.remotePercent}% Remote',
                          textColor: CobaltColors.remoteSoft,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Weekly Rhythm (90d)
        CobaltCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('WEEKLY RHYTHM', style: CobaltText.eyebrow()),
                  const Row(
                    children: [
                      _LegendDot(
                        color: CobaltColors.office,
                        label: 'Office',
                        textColor: CobaltColors.textSecondary,
                      ),
                      SizedBox(width: 10),
                      _LegendDot(
                        color: CobaltColors.remote,
                        label: 'Remote',
                        textColor: CobaltColors.textSecondary,
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 14),
              SizedBox(
                height: 76,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    for (final r in stats.weeklyRhythm)
                      Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Container(
                            width: 18,
                            height: 52,
                            decoration: BoxDecoration(
                              color: CobaltColors.inset,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                if (r.officeFraction > 0)
                                  Container(
                                    height: (52 * r.officeFraction)
                                        .clamp(2.0, 52.0),
                                    color: CobaltColors.office,
                                  ),
                                if (r.remoteFraction > 0)
                                  Container(
                                    height: (52 * r.remoteFraction)
                                        .clamp(2.0, 52.0),
                                    color: CobaltColors.remote,
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            r.letter,
                            style: CobaltText.mono(
                              size: 11,
                              color: CobaltColors.textMuted,
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Typical Window range strip (08:00–20:00)
        CobaltCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('TYPICAL WINDOW', style: CobaltText.eyebrow()),
                  Text(
                    '08:00 – 20:00',
                    style: CobaltText.mono(
                      size: 11,
                      color: CobaltColors.textDim,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              for (final w in stats.typicalWindows) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 30,
                        child: Text(
                          w.dayLabel,
                          style: CobaltText.mono(
                            size: 11,
                            color: CobaltColors.textMuted,
                          ),
                        ),
                      ),
                      Expanded(
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            final trackW = constraints.maxWidth;
                            final startFrac =
                                ((w.startHour - 8) / 12.0).clamp(0.0, 0.95);
                            final endFrac =
                                ((w.endHour - 8) / 12.0).clamp(startFrac + 0.04, 1.0);
                            return Container(
                              height: 8,
                              decoration: BoxDecoration(
                                color: CobaltColors.inset,
                                borderRadius:
                                    BorderRadius.circular(CobaltRadii.pill),
                              ),
                              child: Stack(
                                children: [
                                  Positioned(
                                    left: trackW / 3,
                                    top: 0,
                                    bottom: 0,
                                    child: Container(
                                      width: 1,
                                      color: CobaltColors.hairline,
                                    ),
                                  ),
                                  Positioned(
                                    left: trackW * 2 / 3,
                                    top: 0,
                                    bottom: 0,
                                    child: Container(
                                      width: 1,
                                      color: CobaltColors.hairline,
                                    ),
                                  ),
                                  if (w.hasData)
                                    Positioned(
                                      left: trackW * startFrac,
                                      width: trackW * (endFrac - startFrac),
                                      top: 0,
                                      bottom: 0,
                                      child: Container(
                                        decoration: BoxDecoration(
                                          color: (w.majorityOffice
                                                  ? CobaltColors.office
                                                  : CobaltColors.remote)
                                              .withValues(alpha: 0.85),
                                          borderRadius: BorderRadius.circular(
                                            CobaltRadii.pill,
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 78,
                        child: Text(
                          w.hasData
                              ? '${CobaltFormat.formatMinutesOfDay((w.startHour * 60).round())}–${CobaltFormat.formatMinutesOfDay((w.endHour * 60).round())}'
                              : '—',
                          textAlign: TextAlign.right,
                          style: CobaltText.mono(
                            size: 11,
                            color: w.hasData
                                ? CobaltColors.textSecondary
                                : CobaltColors.textDim,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),

        // 12-Week Activity Heatmap
        CobaltCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('12-WEEK HEATMAP', style: CobaltText.eyebrow()),
                  Text(
                    'Mon → Sun',
                    style: CobaltText.mono(
                      size: 11,
                      color: CobaltColors.textDim,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  for (var w = 0; w < stats.heatmapWeeks.length; w++) ...[
                    if (w > 0) const SizedBox(width: 4),
                    Expanded(
                      child: Column(
                        children: [
                          for (var d = 0; d < 7; d++) ...[
                            if (d > 0) const SizedBox(height: 4),
                            _HeatmapTile(cell: stats.heatmapWeeks[w][d]),
                          ],
                        ],
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    '12w ago',
                    style: TextStyle(
                      fontSize: 11,
                      color: CobaltColors.textMuted,
                    ),
                  ),
                  Row(
                    children: [
                      const Text(
                        'Less',
                        style: TextStyle(
                          fontSize: 11,
                          color: CobaltColors.textMuted,
                        ),
                      ),
                      const SizedBox(width: 6),
                      _Swatch(color: Colors.white.withValues(alpha: 0.06)),
                      const SizedBox(width: 4),
                      _Swatch(color: CobaltColors.remote.withValues(alpha: 0.45)),
                      const SizedBox(width: 4),
                      const _Swatch(color: CobaltColors.remote),
                      const SizedBox(width: 4),
                      const _Swatch(color: CobaltColors.office),
                      const SizedBox(width: 6),
                      const Text(
                        'More',
                        style: TextStyle(
                          fontSize: 11,
                          color: CobaltColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                  const Text(
                    'Now',
                    style: TextStyle(
                      fontSize: 11,
                      color: CobaltColors.textMuted,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _KpiTile extends StatelessWidget {
  final String label;
  final String value;
  final Color? valueColor;

  const _KpiTile({
    required this.label,
    required this.value,
    this.valueColor,
  });

  @override
  Widget build(BuildContext context) {
    return CobaltCard(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
      radius: CobaltRadii.lg,
      child: Column(
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11, color: CobaltColors.textMuted),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: CobaltText.mono(
              size: 14,
              weight: FontWeight.w700,
              color: valueColor ?? CobaltColors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  final Color color;
  final String label;
  final Color textColor;

  const _LegendDot({
    required this.color,
    required this.label,
    required this.textColor,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(label, style: TextStyle(fontSize: 11, color: textColor)),
      ],
    );
  }
}

class _HeatmapTile extends StatelessWidget {
  final HeatmapCellStat cell;
  const _HeatmapTile({required this.cell});

  @override
  Widget build(BuildContext context) {
    Color fill = Colors.white.withValues(alpha: 0.045);
    if (cell.location == 'in-office') {
      fill = cell.hours >= 7.5
          ? CobaltColors.office
          : (cell.hours >= 5.5
              ? CobaltColors.office.withValues(alpha: 0.72)
              : CobaltColors.office.withValues(alpha: 0.42));
    } else if (cell.location == 'remote') {
      fill = cell.hours >= 7
          ? CobaltColors.remote
          : (cell.hours >= 5
              ? CobaltColors.remote.withValues(alpha: 0.72)
              : CobaltColors.remote.withValues(alpha: 0.42));
    }
    final tip = cell.hours > 0
        ? '${CobaltFormat.formatShortDayDate(cell.date)} · ${CobaltFormat.formatCompactHours((cell.hours * 60).round())} ${CobaltFormat.locationLabel(cell.location)}'
        : '${CobaltFormat.formatShortDayDate(cell.date)} · Off';

    return Tooltip(
      message: tip,
      child: AspectRatio(
        aspectRatio: 1,
        child: Container(
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
      ),
    );
  }
}

class _Swatch extends StatelessWidget {
  final Color color;
  const _Swatch({required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 10,
      height: 10,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(2),
      ),
    );
  }
}

class _DonutPainter extends CustomPainter {
  final double officeFraction;
  final double remoteFraction;

  const _DonutPainter({
    required this.officeFraction,
    required this.remoteFraction,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 5;
    final rect = Rect.fromCircle(center: center, radius: radius);

    canvas.drawArc(
      rect,
      0,
      math.pi * 2,
      false,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.06)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 7,
    );

    const startAngle = -math.pi / 2;
    final remoteSweep = remoteFraction * math.pi * 2;
    final officeSweep = officeFraction * math.pi * 2;

    if (remoteSweep > 0) {
      canvas.drawArc(
        rect,
        startAngle,
        remoteSweep,
        false,
        Paint()
          ..color = CobaltColors.remote
          ..style = PaintingStyle.stroke
          ..strokeWidth = 7,
      );
    }
    if (officeSweep > 0) {
      canvas.drawArc(
        rect,
        startAngle + remoteSweep,
        officeSweep,
        false,
        Paint()
          ..color = CobaltColors.office
          ..style = PaintingStyle.stroke
          ..strokeWidth = 7,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _DonutPainter old) =>
      old.officeFraction != officeFraction ||
      old.remoteFraction != remoteFraction;
}
