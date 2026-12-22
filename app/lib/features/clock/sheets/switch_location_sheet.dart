import 'package:flutter/material.dart';
import '../../../core/formatters.dart';
import '../../../theme/cobalt_theme.dart';
import '../../../theme/cobalt_tokens.dart';

/// Route-transition bottom sheet for switching between Office and Remote with an
/// optional commute break excluded from billable shift duration.
class SwitchLocationSheet extends StatefulWidget {
  final String currentLocation;
  final DateTime shiftStartLocal;
  final int targetMinutes;
  final Future<void> Function(String newLocation, int commuteMinutes) onConfirm;

  const SwitchLocationSheet({
    super.key,
    required this.currentLocation,
    required this.shiftStartLocal,
    required this.targetMinutes,
    required this.onConfirm,
  });

  static Future<void> show(
    BuildContext context, {
    required String currentLocation,
    required DateTime shiftStartLocal,
    required int targetMinutes,
    required Future<void> Function(String newLocation, int commuteMinutes)
        onConfirm,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => SwitchLocationSheet(
        currentLocation: currentLocation,
        shiftStartLocal: shiftStartLocal,
        targetMinutes: targetMinutes,
        onConfirm: onConfirm,
      ),
    );
  }

  @override
  State<SwitchLocationSheet> createState() => _SwitchLocationSheetState();
}

class _SwitchLocationSheetState extends State<SwitchLocationSheet> {
  static const List<int> _gapOptions = [0, 15, 25, 30];
  int _selectedGap = 15;
  bool _submitting = false;

  String get _nextLocation =>
      widget.currentLocation == 'in-office' ? 'remote' : 'in-office';

  Future<void> _confirm() async {
    if (_submitting) return;
    setState(() => _submitting = true);
    try {
      await widget.onConfirm(_nextLocation, _selectedGap);
      if (mounted) Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final fromOffice = widget.currentLocation == 'in-office';
    final fromColor = fromOffice ? CobaltColors.office : CobaltColors.remote;
    final toColor = fromOffice ? CobaltColors.remote : CobaltColors.office;
    final fromLabel = CobaltFormat.locationLabel(widget.currentLocation);
    final toLabel = CobaltFormat.locationLabel(_nextLocation);

    final now = DateTime.now();
    final resume = now.add(Duration(minutes: _selectedGap));
    final newFinish = widget.shiftStartLocal.add(
      Duration(minutes: widget.targetMinutes + _selectedGap),
    );
    final bottomInset = MediaQuery.of(context).padding.bottom;

    return Container(
      padding: EdgeInsets.fromLTRB(20, 12, 20, 16 + bottomInset),
      decoration: const BoxDecoration(
        color: CobaltColors.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(CobaltRadii.xxl)),
        border: Border(top: BorderSide(color: CobaltColors.hairline)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: const Color(0xFF3F3F46),
              borderRadius: BorderRadius.circular(CobaltRadii.pill),
            ),
          ),
          const SizedBox(height: 18),

          // Visual route transition strip
          Row(
            children: [
              _RoutePill(label: fromLabel, color: fromColor),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Container(
                          height: 1,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                fromColor.withValues(alpha: 0.65),
                                toColor.withValues(alpha: 0.65),
                              ],
                            ),
                          ),
                        ),
                      ),
                      Flexible(
                        flex: 6,
                        child: Container(
                          margin: const EdgeInsets.symmetric(horizontal: 4),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: CobaltColors.elevated,
                            borderRadius:
                                BorderRadius.circular(CobaltRadii.pill),
                            border: Border.all(color: CobaltColors.hairline),
                          ),
                          child: Text(
                            _selectedGap == 0
                                ? 'No break'
                                : '+${_selectedGap}m break',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: CobaltText.mono(
                              size: 11,
                              color: CobaltColors.textSecondary,
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        child: Container(
                          height: 1,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                fromColor.withValues(alpha: 0.65),
                                toColor.withValues(alpha: 0.65),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              _RoutePill(label: toLabel, color: toColor),
            ],
          ),
          const SizedBox(height: 12),
          const Text(
            "Taking a break to move? It won't count toward your shift target.",
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              color: CobaltColors.textMuted,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 16),

          // Selectable break chips
          Row(
            children: [
              for (var i = 0; i < _gapOptions.length; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(
                  child: _GapChip(
                    label: _gapOptions[i] == 0 ? 'None' : '${_gapOptions[i]}m',
                    selected: _gapOptions[i] == _selectedGap,
                    accent: toColor,
                    onTap: () => setState(() => _selectedGap = _gapOptions[i]),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 16),

          // Live timeline preview
          Container(
            padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 10),
            decoration: BoxDecoration(
              color: CobaltColors.elevated.withValues(alpha: 0.78),
              borderRadius: BorderRadius.circular(CobaltRadii.lg),
              border: Border.all(color: CobaltColors.hairline),
            ),
            child: Row(
              children: [
                Expanded(
                  child: _PreviewCol(
                    label: 'Pause',
                    value: CobaltFormat.formatTime(now),
                    color: CobaltColors.textPrimary,
                  ),
                ),
                Container(
                  width: 1,
                  height: 30,
                  color: CobaltColors.hairline,
                ),
                Expanded(
                  child: _PreviewCol(
                    label: 'Start $toLabel',
                    value: CobaltFormat.formatTime(resume),
                    color: toColor,
                  ),
                ),
                Container(
                  width: 1,
                  height: 30,
                  color: CobaltColors.hairline,
                ),
                Expanded(
                  child: _PreviewCol(
                    label: 'New Finish',
                    value: CobaltFormat.formatTime(newFinish),
                    color: CobaltColors.textPrimary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _submitting ? null : _confirm,
              style: FilledButton.styleFrom(
                backgroundColor: toColor,
                foregroundColor: CobaltColors.canvas,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(CobaltRadii.md),
                ),
              ),
              child: Text(
                _submitting
                    ? 'Switching…'
                    : 'Switch to $toLabel${_selectedGap > 0 ? ' · ${_selectedGap}m break' : ''}',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          TextButton(
            onPressed: _submitting ? null : () => Navigator.of(context).pop(),
            child: const Text(
              'Cancel',
              style: TextStyle(fontSize: 13, color: CobaltColors.textMuted),
            ),
          ),
        ],
      ),
    );
  }
}

class _RoutePill extends StatelessWidget {
  final String label;
  final Color color;

  const _RoutePill({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(CobaltRadii.pill),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class _GapChip extends StatelessWidget {
  final String label;
  final bool selected;
  final Color accent;
  final VoidCallback onTap;

  const _GapChip({
    required this.label,
    required this.selected,
    required this.accent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(CobaltRadii.md),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(vertical: 11),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected
              ? accent.withValues(alpha: 0.15)
              : CobaltColors.elevated,
          borderRadius: BorderRadius.circular(CobaltRadii.md),
          border: Border.all(
            color: selected
                ? accent.withValues(alpha: 0.55)
                : CobaltColors.hairline,
          ),
        ),
        child: Text(
          label,
          style: CobaltText.mono(
            size: 12,
            weight: FontWeight.w600,
            color: selected ? accent : CobaltColors.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _PreviewCol extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _PreviewCol({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 11,
            color: CobaltColors.textMuted,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          value,
          style: CobaltText.mono(
            size: 14,
            weight: FontWeight.w600,
            color: color,
          ),
        ),
      ],
    );
  }
}
