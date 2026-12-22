import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../api/models.dart';
import '../../core/formatters.dart';
import '../../services/platform/platform_services.dart';
import '../../theme/cobalt_theme.dart';
import '../../theme/cobalt_tokens.dart';
import '../../widgets/cobalt_card.dart';
import '../../widgets/cobalt_segmented.dart';
import '../../widgets/cobalt_toast.dart';
import '../../widgets/cobalt_toggle.dart';
import '../clock/clock_notifier.dart';

export '../../core/warsaw_time.dart';

/// Unified Reports screen mirroring the Cobalt mockup:
/// - Single container with live DOCX/XLSX preview banner
/// - Segmented report type cards (`Contract .docx` | `Workbook .xlsx`)
/// - Month preset selector or custom date range pickers (`.xlsx`)
/// - Single pill-styled inline Contract dropdown (no duplicate summary pill)
/// - Workbook chart toggles + Auto Monthly Report toggle
/// - Restrained tinted `Generate & Download` button
class ReportsScreen extends ConsumerStatefulWidget {
  const ReportsScreen({super.key});

  @override
  ConsumerState<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends ConsumerState<ReportsScreen> {
  String _reportType = 'docx'; // 'docx' | 'xlsx'
  late DateTime _selectedMonth;
  late DateTime _customStart;
  late DateTime _customEnd;
  bool _useCustomRange = false;
  bool _contractDropdownOpen = false;
  String? _selectedRegimeId;
  bool _generating = false;

  ContractProfile? _profile;
  final Map<String, bool> _charts = {
    'dailyHours': true,
    'locationSplit': true,
    'cumulativePace': true,
    'weekdayAvg': false,
  };
  bool _autoMonthlyReport = true;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _selectedMonth = DateTime(now.year, now.month, 1);
    _customStart = _selectedMonth;
    _customEnd = DateTime(now.year, now.month + 1, 0);
    Future.microtask(_loadProfile);
  }

  Future<void> _loadProfile() async {
    try {
      final profile =
          await ref.read(apiClientProvider).getContractProfileModel();
      if (!mounted) return;
      setState(() {
        _profile = profile;
        final regimes = _effectiveRegimes(profile);
        if (_selectedRegimeId == null && regimes.isNotEmpty) {
          _selectedRegimeId = regimes.first.id;
        }
      });
    } catch (_) {
      // Keep graceful fallback UI if offline or unconfigured
    }
  }

  List<ContractRegime> _effectiveRegimes(ContractProfile? profile) {
    if (profile == null) return const [];
    if (profile.regimes.isNotEmpty) {
      final sorted = List<ContractRegime>.from(profile.regimes)
        ..sort((a, b) => b.effectiveFrom.compareTo(a.effectiveFrom));
      return sorted;
    }
    return [
      ContractRegime(
        id: 'default',
        effectiveFrom: profile.contractDate.isNotEmpty
            ? profile.contractDate
            : CobaltFormat.dateKey(DateTime.now()),
        monthlyHours: profile.monthlyHours,
        hourlyRatePln: profile.hourlyRatePln,
        grossAmountPln: profile.grossAmountPln,
        label: 'v1',
      ),
    ];
  }

  List<DateTime> _monthOptions() {
    final now = DateTime.now();
    return [
      for (var i = 0; i < 6; i++) DateTime(now.year, now.month - i, 1),
    ];
  }

  Future<void> _pickCustomDate({required bool isStart}) async {
    final initial = isStart ? _customStart : _customEnd;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2024, 1, 1),
      lastDate: DateTime(2030, 12, 31),
    );
    if (picked == null) return;
    setState(() {
      if (isStart) {
        _customStart = picked;
        if (_customEnd.isBefore(_customStart)) _customEnd = _customStart;
      } else {
        _customEnd = picked;
        if (_customStart.isAfter(_customEnd)) _customStart = _customEnd;
      }
    });
  }

  Future<void> _generate() async {
    if (_generating) return;
    setState(() => _generating = true);
    final isDocx = _reportType == 'docx';
    final start = isDocx || !_useCustomRange
        ? _selectedMonth
        : _customStart;
    final end = isDocx || !_useCustomRange
        ? DateTime(_selectedMonth.year, _selectedMonth.month + 1, 0)
        : _customEnd;

    try {
      final res = await ref.read(apiClientProvider).generateReport(
            startDate: start,
            endDate: end,
            format: _reportType,
            preset: isDocx ? 'formal' : 'full',
          );
      await ref.read(reportFileServiceProvider).saveAndOpenReport(
            bytes: res.bytes,
            filename: res.filename,
          );
      if (mounted) {
        showCobaltToast(
          context,
          'Generated ${CobaltFormat.formatShortMonthYear(start)} ${isDocx ? 'contract.docx' : 'workbook.xlsx'}',
          dotColor: CobaltColors.remote,
        );
      }
    } catch (e) {
      if (mounted) {
        showCobaltToast(
          context,
          'Report generation failed: $e',
          dotColor: CobaltColors.danger,
        );
      }
    } finally {
      if (mounted) setState(() => _generating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDocx = _reportType == 'docx';
    final regimes = _effectiveRegimes(_profile);
    final selectedRegime = regimes
            .where((r) => r.id == _selectedRegimeId)
            .firstOrNull ??
        regimes.firstOrNull;
    final grossPln = selectedRegime != null
        ? (selectedRegime.grossAmountPln ??
            selectedRegime.monthlyHours * selectedRegime.hourlyRatePln)
        : 0;
    final monthOptions = _monthOptions();
    final periodTitle = !isDocx && _useCustomRange
        ? '${CobaltFormat.dateKey(_customStart)} → ${CobaltFormat.dateKey(_customEnd)}'
        : CobaltFormat.formatMonthYear(_selectedMonth);
    final activeChartsCount = _charts.values.where((v) => v).length;

    final accent = isDocx ? CobaltColors.office : CobaltColors.planned;
    final accentSoft =
        isDocx ? CobaltColors.officeText : CobaltColors.plannedText;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
      children: [
        CobaltCard(
          padding: const EdgeInsets.all(16),
          radius: CobaltRadii.xxl,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Inspired live document preview strip
              AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(CobaltRadii.lg),
                  border: Border.all(color: accent.withValues(alpha: 0.25)),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 42,
                      height: 46,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(CobaltRadii.md),
                        border: Border.all(color: accent.withValues(alpha: 0.35)),
                      ),
                      child: Text(
                        isDocx ? 'DOCX' : 'XLSX',
                        style: CobaltText.mono(
                          size: 11,
                          weight: FontWeight.w700,
                          color: accentSoft,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isDocx ? 'Formal Contract' : 'Timesheet Workbook',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: CobaltColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            periodTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: CobaltText.mono(
                              size: 11,
                              color: CobaltColors.textSecondary
                                  .withValues(alpha: 0.8),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          isDocx
                              ? CobaltFormat.formatPln(grossPln)
                              : '$activeChartsCount charts',
                          style: CobaltText.mono(
                            size: 12,
                            weight: FontWeight.w700,
                            color: accentSoft,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          isDocx
                              ? (selectedRegime != null
                                  ? '${selectedRegime.monthlyHours.round()}h'
                                  : '—')
                              : (_autoMonthlyReport ? 'Auto · 1st' : 'Manual'),
                          style: CobaltText.mono(
                            size: 11,
                            color: accentSoft.withValues(alpha: 0.78),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // Visual segmented report type selector
              CobaltSegmented<String>(
                selected: _reportType,
                onChanged: (v) => setState(() {
                  _reportType = v;
                  _contractDropdownOpen = false;
                }),
                radius: CobaltRadii.lg,
                backgroundColor: CobaltColors.inset,
                options: const [
                  CobaltSegmentOption(
                    value: 'docx',
                    label: 'Contract .docx',
                    activeColor: CobaltColors.office,
                    activeTextColor: CobaltColors.officeText,
                    showDot: true,
                  ),
                  CobaltSegmentOption(
                    value: 'xlsx',
                    label: 'Workbook .xlsx',
                    activeColor: CobaltColors.planned,
                    activeTextColor: CobaltColors.plannedText,
                    showDot: true,
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Date range
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('DATE RANGE', style: CobaltText.eyebrow()),
                  if (!isDocx)
                    GestureDetector(
                      onTap: () =>
                          setState(() => _useCustomRange = !_useCustomRange),
                      child: Text(
                        _useCustomRange ? 'Use month' : 'Custom range',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: CobaltColors.plannedSoft,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              if (!isDocx && _useCustomRange)
                Row(
                  children: [
                    Expanded(
                      child: _DateFieldButton(
                        label: CobaltFormat.dateKey(_customStart),
                        onTap: () => _pickCustomDate(isStart: true),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _DateFieldButton(
                        label: CobaltFormat.dateKey(_customEnd),
                        onTap: () => _pickCustomDate(isStart: false),
                      ),
                    ),
                  ],
                )
              else
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: CobaltColors.elevated.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(CobaltRadii.md),
                    border: Border.all(color: CobaltColors.hairline),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<DateTime>(
                      value: monthOptions.firstWhere(
                        (m) =>
                            m.year == _selectedMonth.year &&
                            m.month == _selectedMonth.month,
                        orElse: () => monthOptions.first,
                      ),
                      isExpanded: true,
                      dropdownColor: CobaltColors.elevated,
                      iconEnabledColor: CobaltColors.textMuted,
                      style: const TextStyle(
                        fontSize: 13,
                        color: CobaltColors.textPrimary,
                      ),
                      items: [
                        for (final m in monthOptions)
                          DropdownMenuItem(
                            value: m,
                            child: Text(
                              '${CobaltFormat.formatMonthYear(m)} (01–${DateTime(m.year, m.month + 1, 0).day})',
                            ),
                          ),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        setState(() {
                          _selectedMonth = value;
                          _customStart = value;
                          _customEnd = DateTime(value.year, value.month + 1, 0);
                        });
                      },
                    ),
                  ),
                ),
              const SizedBox(height: 16),

              if (isDocx) ...[
                // Single pill-styled custom Contract dropdown (no duplicate summary pill)
                Text('CONTRACT', style: CobaltText.eyebrow()),
                const SizedBox(height: 6),
                InkWell(
                  borderRadius: BorderRadius.circular(CobaltRadii.md),
                  onTap: regimes.isEmpty
                      ? null
                      : () => setState(
                            () => _contractDropdownOpen = !_contractDropdownOpen,
                          ),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 11,
                    ),
                    decoration: BoxDecoration(
                      color: CobaltColors.office.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(CobaltRadii.md),
                      border: Border.all(
                        color: CobaltColors.office.withValues(
                          alpha: _contractDropdownOpen ? 0.58 : 0.30,
                        ),
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            selectedRegime != null
                                ? '${selectedRegime.label ?? selectedRegime.id} · ${selectedRegime.monthlyHours.round()}h/mo · ${selectedRegime.hourlyRatePln.round()} PLN/h'
                                : 'No contract configured',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: CobaltText.mono(
                              size: 11,
                              color: CobaltColors.officeText,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          CobaltFormat.formatPln(grossPln),
                          style: CobaltText.mono(
                            size: 11,
                            weight: FontWeight.w700,
                            color: CobaltColors.officeText,
                          ),
                        ),
                        const SizedBox(width: 4),
                        AnimatedRotation(
                          duration: const Duration(milliseconds: 160),
                          turns: _contractDropdownOpen ? 0.5 : 0,
                          child: const Icon(
                            Icons.keyboard_arrow_down_rounded,
                            size: 18,
                            color: CobaltColors.officeText,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (_contractDropdownOpen && regimes.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: CobaltColors.elevated.withValues(alpha: 0.96),
                      borderRadius: BorderRadius.circular(CobaltRadii.md),
                      border: Border.all(color: CobaltColors.hairline),
                    ),
                    child: Column(
                      children: [
                        for (final r in regimes)
                          InkWell(
                            borderRadius: BorderRadius.circular(CobaltRadii.sm),
                            onTap: () => setState(() {
                              _selectedRegimeId = r.id;
                              _contractDropdownOpen = false;
                            }),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 9,
                              ),
                              decoration: BoxDecoration(
                                color: r.id == _selectedRegimeId
                                    ? CobaltColors.office.withValues(alpha: 0.15)
                                    : Colors.transparent,
                                borderRadius:
                                    BorderRadius.circular(CobaltRadii.sm),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      '${r.label ?? r.id} · ${r.monthlyHours.round()}h/mo · ${r.hourlyRatePln.round()} PLN/h',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: CobaltText.mono(
                                        size: 11,
                                        color: r.id == _selectedRegimeId
                                            ? CobaltColors.officeText
                                            : CobaltColors.textSecondary,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    CobaltFormat.formatPln(
                                      r.grossAmountPln ??
                                          r.monthlyHours * r.hourlyRatePln,
                                    ),
                                    style: CobaltText.mono(
                                      size: 11,
                                      weight: FontWeight.w600,
                                      color: r.id == _selectedRegimeId
                                          ? CobaltColors.officeText
                                          : CobaltColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ] else ...[
                Text('INCLUDED CHARTS', style: CobaltText.eyebrow()),
                const SizedBox(height: 8),
                GridView.count(
                  crossAxisCount: 2,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: 6,
                  crossAxisSpacing: 6,
                  childAspectRatio: 3.4,
                  children: [
                    for (final entry in const [
                      ('dailyHours', 'Daily Hours'),
                      ('locationSplit', 'Office vs Remote'),
                      ('cumulativePace', 'Cumulative Pace'),
                      ('weekdayAvg', 'Weekday Averages'),
                    ])
                      _ChartToggleChip(
                        label: entry.$2,
                        active: _charts[entry.$1] ?? false,
                        onTap: () => setState(
                          () => _charts[entry.$1] =
                              !(_charts[entry.$1] ?? false),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.only(top: 12),
                  decoration: const BoxDecoration(
                    border: Border(
                      top: BorderSide(color: CobaltColors.hairlineSubtle),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Auto Monthly Report',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                color: CobaltColors.textPrimary,
                              ),
                            ),
                            SizedBox(height: 2),
                            Text(
                              'Runs on the 1st of each month',
                              style: TextStyle(
                                fontSize: 11,
                                color: CobaltColors.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      CobaltToggle(
                        value: _autoMonthlyReport,
                        activeColor: CobaltColors.planned,
                        semanticsLabel: 'Toggle auto monthly report',
                        onChanged: (next) {
                          setState(() => _autoMonthlyReport = next);
                          showCobaltToast(
                            context,
                            next
                                ? 'Monthly auto-report enabled (1st of month)'
                                : 'Monthly auto-report disabled',
                            dotColor: next
                                ? CobaltColors.remote
                                : CobaltColors.textMuted,
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 18),

              // Restrained tinted Generate CTA
              SizedBox(
                height: 46,
                child: OutlinedButton(
                  onPressed: _generating ? null : _generate,
                  style: OutlinedButton.styleFrom(
                    backgroundColor: accent.withValues(alpha: 0.20),
                    side: BorderSide(color: accent.withValues(alpha: 0.45)),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(CobaltRadii.md),
                    ),
                  ),
                  child: Text(
                    _generating
                        ? 'Generating…'
                        : 'Generate & Download ${isDocx ? '.docx' : '.xlsx'}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: accentSoft,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DateFieldButton extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const _DateFieldButton({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(CobaltRadii.md),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: CobaltColors.elevated.withValues(alpha: 0.85),
          borderRadius: BorderRadius.circular(CobaltRadii.md),
          border: Border.all(color: CobaltColors.hairline),
        ),
        child: Text(label, style: CobaltText.mono(size: 11)),
      ),
    );
  }
}

class _ChartToggleChip extends StatelessWidget {
  final String label;
  final bool active;
  final VoidCallback onTap;

  const _ChartToggleChip({
    required this.label,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(CobaltRadii.md),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: active
              ? CobaltColors.planned.withValues(alpha: 0.15)
              : CobaltColors.elevated.withValues(alpha: 0.72),
          borderRadius: BorderRadius.circular(CobaltRadii.md),
          border: Border.all(
            color: active
                ? CobaltColors.planned.withValues(alpha: 0.40)
                : CobaltColors.hairlineSubtle,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: active
                    ? CobaltColors.plannedSoft
                    : const Color(0xFF52525B),
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                  color: active
                      ? CobaltColors.plannedText
                      : CobaltColors.textMuted,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
