import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../api/models.dart';
import '../../core/formatters.dart';
import '../../theme/cobalt_theme.dart';
import '../../theme/cobalt_tokens.dart';
import '../../widgets/cobalt_card.dart';
import '../../widgets/cobalt_toast.dart';
import '../reports/forecast_provider.dart';

/// Shift Plan screen mirroring the Cobalt mockup:
/// - No "Bayesian" jargon, no row-cap badge, no exposed strategy switcher
/// - Smart Autofill + Clear actions
/// - Tri-state day rows (`Auto` / `Pinned` / `Excl`) with `- / +` 30m steppers
/// - Sticky `Save Plan & Sync Widget` footer button
class PlanScreen extends ConsumerStatefulWidget {
  const PlanScreen({super.key});

  @override
  ConsumerState<PlanScreen> createState() => _PlanScreenState();
}

class _PlanScreenState extends ConsumerState<PlanScreen> {
  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      final current = ref.read(forecastPlannerProvider);
      if (current.forecast == null && !current.isLoading) {
        ref
            .read(forecastPlannerProvider.notifier)
            .loadMonth(CobaltFormat.monthKey(DateTime.now()));
      }
    });
  }

  Future<void> _save() async {
    final result =
        await ref.read(forecastPlannerProvider.notifier).saveAndSyncPlan();
    if (!mounted) return;
    if (result != null) {
      showCobaltToast(
        context,
        'Plan saved · Widget synced',
        dotColor: CobaltColors.planned,
      );
    } else {
      final err = ref.read(forecastPlannerProvider).error ?? 'Save failed';
      showCobaltToast(context, err, dotColor: CobaltColors.danger);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(forecastPlannerProvider);
    final notifier = ref.read(forecastPlannerProvider.notifier);
    final forecast = state.forecast;
    final monthDate =
        CobaltFormat.parseDateKey('${state.month}-01') ?? DateTime.now();
    final shortMonth = CobaltFormat.formatShortMonthYear(monthDate);

    final summary = forecast?.summary;
    final goalMins = summary?.goalMinutes ?? 0;
    final recordedMins = summary?.recordedMinutes ?? 0;
    final plannedMins = summary?.plannedMinutes ?? 0;
    final totalMins = recordedMins + plannedMins;
    final isExact = goalMins > 0 && totalMins == goalMins;

    return Column(
      children: [
        Expanded(
          child: RefreshIndicator(
            color: CobaltColors.planned,
            backgroundColor: CobaltColors.surface,
            onRefresh: () => notifier.loadMonth(state.month),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
              children: [
                // Summary equation card (clean: no Bayesian, no 23 rows badge)
                CobaltCard(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Flexible(
                            child: Text(
                              'SHIFT PLAN · ${shortMonth.toUpperCase()}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: CobaltText.eyebrow(),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            flex: 0,
                            child: Text(
                              goalMins > 0
                                  ? '${isExact ? '✓ ' : ''}${CobaltFormat.formatHoursMinutes(totalMins)} / ${CobaltFormat.formatCompactHours(goalMins)}'
                                  : '—',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: CobaltText.mono(
                                size: 11,
                                weight: FontWeight.w600,
                                color: isExact
                                    ? CobaltColors.remoteSoft
                                    : CobaltColors.officeSoft,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Flexible(
                            child: Text.rich(
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              TextSpan(
                                text: 'Logged ',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: CobaltColors.textMuted,
                                ),
                                children: [
                                  TextSpan(
                                    text: CobaltFormat.formatCompactHours(
                                      recordedMins,
                                    ),
                                    style: CobaltText.mono(
                                      size: 12,
                                      weight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text.rich(
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.right,
                              TextSpan(
                                text: 'Planned ',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: CobaltColors.textMuted,
                                ),
                                children: [
                                  TextSpan(
                                    text: CobaltFormat.formatHoursMinutes(
                                      plannedMins,
                                    ),
                                    style: CobaltText.mono(
                                      size: 12,
                                      weight: FontWeight.w700,
                                      color: CobaltColors.plannedSoft,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                // Smart Autofill + Clear (no exposed strategy picker)
                Row(
                  children: [
                    Expanded(
                      child: InkWell(
                        borderRadius: BorderRadius.circular(CobaltRadii.md),
                        onTap: state.isLoading
                            ? null
                            : () async {
                                await notifier.smartAutofill();
                                if (context.mounted) {
                                  showCobaltToast(
                                    context,
                                    'Plan updated',
                                    dotColor: CobaltColors.planned,
                                  );
                                }
                              },
                        child: Container(
                          height: 44,
                          decoration: BoxDecoration(
                            color: CobaltColors.planned.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(CobaltRadii.md),
                            border: Border.all(
                              color:
                                  CobaltColors.planned.withValues(alpha: 0.35),
                            ),
                          ),
                          child: const Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.bolt_rounded,
                                size: 16,
                                color: CobaltColors.plannedSoft,
                              ),
                              SizedBox(width: 6),
                              Text(
                                'Smart Autofill',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: CobaltColors.plannedText,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    InkWell(
                      borderRadius: BorderRadius.circular(CobaltRadii.md),
                      onTap: () {
                        notifier.clearAutoOverrides();
                        showCobaltToast(
                          context,
                          'Cleared planned shifts',
                          dotColor: CobaltColors.textMuted,
                        );
                      },
                      child: Container(
                        height: 44,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: CobaltColors.surface.withValues(alpha: 0.65),
                          borderRadius: BorderRadius.circular(CobaltRadii.md),
                          border: Border.all(color: CobaltColors.hairline),
                        ),
                        child: const Text(
                          'Clear',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: CobaltColors.textSecondary,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),

                if (forecast?.todayContext.hasCompletedShift == true) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 9,
                    ),
                    decoration: BoxDecoration(
                      color: CobaltColors.remote.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(CobaltRadii.md),
                      border: Border.all(
                        color: CobaltColors.remote.withValues(alpha: 0.22),
                      ),
                    ),
                    child: const Row(
                      children: [
                        _Dot(color: CobaltColors.remote),
                        SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Today logged — planning starts tomorrow',
                            style: TextStyle(
                              fontSize: 11,
                              color: CobaltColors.remoteSoft,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                if (state.error != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: CobaltColors.danger.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(CobaltRadii.md),
                      border: Border.all(
                        color: CobaltColors.danger.withValues(alpha: 0.30),
                      ),
                    ),
                    child: Text(
                      state.error!,
                      style: const TextStyle(
                        fontSize: 11,
                        color: CobaltColors.dangerSoft,
                      ),
                    ),
                  ),
                ],

                const SizedBox(height: 12),

                if (state.isLoading && forecast == null)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 48),
                    child: Center(
                      child: CircularProgressIndicator(
                        color: CobaltColors.planned,
                      ),
                    ),
                  )
                else if (forecast == null || forecast.days.isEmpty)
                  const CobaltCard(
                    child: Center(
                      child: Text(
                        'No remaining days to plan this month.',
                        style: TextStyle(
                          fontSize: 12,
                          color: CobaltColors.textMuted,
                        ),
                      ),
                    ),
                  )
                else
                  for (final day in forecast.days) ...[
                    _PlannerDayRow(
                      day: day,
                      onCycleState: () => notifier.cycleDayState(day.date),
                      onStepMinutes: (delta) {
                        final next = (day.minutes + delta).clamp(0, 720);
                        notifier.pinDayMinutes(day.date, next);
                      },
                    ),
                    const SizedBox(height: 6),
                  ],
              ],
            ),
          ),
        ),

        // Sticky Save CTA
        Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          decoration: const BoxDecoration(
            color: Color(0x9909090B),
            border: Border(top: BorderSide(color: CobaltColors.hairline)),
          ),
          child: SizedBox(
            width: double.infinity,
            height: 46,
            child: FilledButton(
              onPressed: state.isSaving ? null : _save,
              style: FilledButton.styleFrom(
                backgroundColor: state.isDirty
                    ? CobaltColors.planned
                    : CobaltColors.textPrimary,
                foregroundColor: CobaltColors.canvas,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(CobaltRadii.md),
                ),
              ),
              child: Text(
                state.isSaving
                    ? 'Saving…'
                    : (state.isDirty
                        ? 'Save Plan & Sync Widget (Unsaved)'
                        : 'Save Plan & Sync Widget'),
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _PlannerDayRow extends StatelessWidget {
  final ForecastDay day;
  final VoidCallback onCycleState;
  final ValueChanged<int> onStepMinutes;

  const _PlannerDayRow({
    required this.day,
    required this.onCycleState,
    required this.onStepMinutes,
  });

  @override
  Widget build(BuildContext context) {
    final dt = CobaltFormat.parseDateKey(day.date);
    final label =
        dt != null ? CobaltFormat.formatShortDayDate(dt) : day.date;
    final isExcluded = day.state == PlannerDayState.excluded;
    final isPinned = day.state == PlannerDayState.pinned;
    final isOffice = day.suggestedLocation == 'in-office';

    final pillBg = isExcluded
        ? CobaltColors.elevated.withValues(alpha: 0.8)
        : (isPinned
            ? CobaltColors.office.withValues(alpha: 0.15)
            : CobaltColors.planned.withValues(alpha: 0.15));
    final pillBorder = isExcluded
        ? CobaltColors.hairlineSubtle
        : (isPinned
            ? CobaltColors.office.withValues(alpha: 0.30)
            : CobaltColors.planned.withValues(alpha: 0.30));
    final pillTextColor = isExcluded
        ? CobaltColors.textMuted
        : (isPinned ? CobaltColors.officeSoft : CobaltColors.plannedSoft);
    final pillLabel = isExcluded ? 'Excl' : (isPinned ? 'Pinned' : 'Auto');

    return Opacity(
      opacity: isExcluded ? 0.62 : 1.0,
      child: CobaltCard(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        radius: CobaltRadii.md,
        blurSigma: 6,
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: CobaltText.mono(
                      size: 12,
                      weight: FontWeight.w500,
                      color: isExcluded
                          ? CobaltColors.textMuted
                          : CobaltColors.textPrimary,
                    ).copyWith(
                      decoration:
                          isExcluded ? TextDecoration.lineThrough : null,
                    ),
                  ),
                  const SizedBox(height: 2),
                  if (day.isHoliday)
                    Text(
                      'Holiday · ${day.holidayName ?? 'Public holiday'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        color: CobaltColors.dangerSoft,
                      ),
                    )
                  else
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _Dot(
                          color: isOffice
                              ? CobaltColors.office
                              : CobaltColors.remote,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          isOffice ? 'Office' : 'Remote',
                          style: TextStyle(
                            fontSize: 11,
                            color: isOffice
                                ? CobaltColors.officeSoft
                                : CobaltColors.remoteSoft,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            InkWell(
              borderRadius: BorderRadius.circular(CobaltRadii.sm),
              onTap: onCycleState,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                decoration: BoxDecoration(
                  color: pillBg,
                  borderRadius: BorderRadius.circular(CobaltRadii.sm),
                  border: Border.all(color: pillBorder),
                ),
                child: Text(
                  pillLabel,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: pillTextColor,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            _SmallStepButton(
              label: '-',
              onTap: () => onStepMinutes(-30),
            ),
            SizedBox(
              width: 48,
              child: Text(
                day.minutes > 0
                    ? CobaltFormat.formatHoursMinutes(day.minutes)
                    : 'Off',
                textAlign: TextAlign.center,
                style: CobaltText.mono(
                  size: 11,
                  weight: FontWeight.w600,
                  color: day.minutes > 0
                      ? CobaltColors.textPrimary
                      : CobaltColors.textDim,
                ),
              ),
            ),
            _SmallStepButton(
              label: '+',
              onTap: () => onStepMinutes(30),
            ),
          ],
        ),
      ),
    );
  }
}

class _SmallStepButton extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const _SmallStepButton({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: onTap,
      child: Container(
        width: 28,
        height: 28,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: CobaltColors.elevated.withValues(alpha: 0.8),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: CobaltColors.hairline),
        ),
        child: Text(
          label,
          style: CobaltText.mono(
            size: 13,
            color: CobaltColors.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  final Color color;
  const _Dot({required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 6,
      height: 6,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}
