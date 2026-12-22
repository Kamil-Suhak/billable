import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/formatters.dart';
import '../../theme/cobalt_theme.dart';
import '../../theme/cobalt_tokens.dart';
import '../../widgets/cobalt_card.dart';
import 'shift_model.dart';
import 'shift_stats.dart';
import 'shifts_notifier.dart';

/// First-class Shift History screen with collapsible monthly accordions
/// (current month expanded, older months collapsed) and a top button to open Stats.
class ShiftsScreen extends ConsumerStatefulWidget {
  final VoidCallback onOpenStats;

  const ShiftsScreen({
    super.key,
    required this.onOpenStats,
  });

  @override
  ConsumerState<ShiftsScreen> createState() => _ShiftsScreenState();
}

class _ShiftsScreenState extends ConsumerState<ShiftsScreen> {
  final Map<String, bool> _expanded = {};
  bool _loadingEarlier = false;

  String _currentMonthTitle() => CobaltFormat.formatMonthYear(DateTime.now());

  bool _isExpanded(String monthTitle, bool isFirst) {
    if (_expanded.containsKey(monthTitle)) return _expanded[monthTitle]!;
    return monthTitle == _currentMonthTitle() || isFirst && _expanded.isEmpty && monthTitle == _currentMonthTitle();
  }

  Future<void> _loadEarlier() async {
    if (_loadingEarlier) return;
    setState(() => _loadingEarlier = true);
    try {
      await ref.read(shiftsProvider.notifier).loadEarlierShifts();
    } finally {
      if (mounted) setState(() => _loadingEarlier = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final shiftsAsync = ref.watch(shiftsProvider);

    return shiftsAsync.when(
      loading: () => const Center(
        child: CircularProgressIndicator(color: CobaltColors.planned),
      ),
      error: (err, _) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: CobaltCard(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Failed to load shifts',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: CobaltColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '$err',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 11,
                    color: CobaltColors.textMuted,
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: () => ref.read(shiftsProvider.notifier).refresh(),
                  child: const Text('Retry'),
                ),
              ],
            ),
          ),
        ),
      ),
      data: (shifts) {
        final stats = computeShiftStats(shifts);
        final grouped = _groupByMonth(shifts);
        final statsSubtitle = stats.totalShifts > 0
            ? '${stats.officePercent}% Office · Avg ${CobaltFormat.formatHoursMinutes(stats.avgShiftMinutes)} · 12w heatmap'
            : 'No shifts logged yet';

        return RefreshIndicator(
          color: CobaltColors.planned,
          backgroundColor: CobaltColors.surface,
          onRefresh: () => ref.read(shiftsProvider.notifier).refresh(),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
            children: [
              // Stats & Patterns entry card
              CobaltTapCard(
                onTap: widget.onOpenStats,
                padding: const EdgeInsets.all(14),
                borderColor: CobaltColors.hairline,
                child: Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: CobaltColors.planned.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(CobaltRadii.md),
                        border: Border.all(
                          color: CobaltColors.planned.withValues(alpha: 0.30),
                        ),
                      ),
                      child: const Icon(
                        Icons.bar_chart_rounded,
                        size: 20,
                        color: CobaltColors.plannedSoft,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Stats & Patterns',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: CobaltColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            statsSubtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: CobaltText.mono(
                              size: 11,
                              color: CobaltColors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Icon(
                      Icons.chevron_right_rounded,
                      size: 20,
                      color: CobaltColors.textMuted,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              if (grouped.isEmpty)
                const CobaltCard(
                  child: Center(
                    child: Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: Text(
                        'No recorded shifts yet.',
                        style: TextStyle(
                          fontSize: 12,
                          color: CobaltColors.textMuted,
                        ),
                      ),
                    ),
                  ),
                )
              else
                for (var i = 0; i < grouped.length; i++) ...[
                  _MonthAccordionCard(
                    monthTitle: grouped[i].title,
                    shifts: grouped[i].shifts,
                    expanded: _isExpanded(grouped[i].title, i == 0),
                    onToggle: () {
                      final key = grouped[i].title;
                      final current = _isExpanded(key, i == 0);
                      setState(() => _expanded[key] = !current);
                    },
                  ),
                  const SizedBox(height: 10),
                ],

              const SizedBox(height: 4),
              Center(
                child: TextButton(
                  onPressed: _loadingEarlier ? null : _loadEarlier,
                  child: Text(
                    _loadingEarlier ? 'Loading earlier…' : 'Load earlier shifts',
                    style: const TextStyle(
                      fontSize: 12,
                      color: CobaltColors.textMuted,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  List<({String title, List<ShiftRecord> shifts})> _groupByMonth(
    List<ShiftRecord> shifts,
  ) {
    final map = <String, List<ShiftRecord>>{};
    for (final s in shifts) {
      final title = CobaltFormat.formatMonthYear(s.startTime);
      map.putIfAbsent(title, () => []).add(s);
    }
    return map.entries
        .map((e) => (title: e.key, shifts: e.value))
        .toList();
  }
}

class _MonthAccordionCard extends StatelessWidget {
  final String monthTitle;
  final List<ShiftRecord> shifts;
  final bool expanded;
  final VoidCallback onToggle;

  const _MonthAccordionCard({
    required this.monthTitle,
    required this.shifts,
    required this.expanded,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final totalMins = shifts.fold<int>(0, (s, r) => s + r.duration.inMinutes);

    return CobaltCard(
      padding: EdgeInsets.zero,
      color: CobaltColors.surface.withValues(alpha: 0.56),
      child: Column(
        children: [
          InkWell(
            onTap: onToggle,
            borderRadius: BorderRadius.circular(CobaltRadii.xl),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
              child: Row(
                children: [
                  AnimatedRotation(
                    duration: const Duration(milliseconds: 180),
                    turns: expanded ? 0.25 : 0.0,
                    child: const Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: CobaltColors.textMuted,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      monthTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: CobaltColors.textPrimary,
                      ),
                    ),
                  ),
                  Text(
                    '${CobaltFormat.formatHoursMinutes(totalMins)} · ${shifts.length} ${shifts.length == 1 ? 'shift' : 'shifts'}',
                    style: CobaltText.mono(
                      size: 11,
                      color: CobaltColors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (expanded) ...[
            const Divider(height: 1, color: CobaltColors.hairlineSubtle),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
              child: Column(
                children: [
                  for (var i = 0; i < shifts.length; i++) ...[
                    if (i > 0) const SizedBox(height: 6),
                    _ShiftRowCard(shift: shifts[i]),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ShiftRowCard extends StatelessWidget {
  final ShiftRecord shift;

  const _ShiftRowCard({required this.shift});

  @override
  Widget build(BuildContext context) {
    final accent = shift.isInOffice ? CobaltColors.office : CobaltColors.remote;
    final dateStr = CobaltFormat.formatShortDayDate(shift.startTime);
    final window =
        '${CobaltFormat.formatTime(shift.startTime)} – ${CobaltFormat.formatTime(shift.endTime)}';

    return Container(
      decoration: BoxDecoration(
        color: CobaltColors.surface.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(CobaltRadii.md),
        border: Border.all(color: CobaltColors.hairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: IntrinsicHeight(
        child: Row(
          children: [
            Container(width: 3, color: accent),
            Expanded(
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            dateStr,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: CobaltColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            window,
                            style: CobaltText.mono(
                              size: 11,
                              color: CobaltColors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          shift.durationFormatted,
                          style: CobaltText.mono(
                            size: 12,
                            weight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          shift.isInOffice ? 'Office' : 'Remote',
                          style: TextStyle(
                            fontSize: 11,
                            color: accent,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
