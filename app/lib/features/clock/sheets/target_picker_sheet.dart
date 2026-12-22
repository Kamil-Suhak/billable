import 'package:flutter/material.dart';
import '../../../core/formatters.dart';
import '../../../theme/cobalt_theme.dart';
import '../../../theme/cobalt_tokens.dart';
import '../target_snap.dart';

/// Bottom sheet for adjusting shift target duration in 30m steps or snapping cleanly to :00/:30.
class TargetPickerSheet extends StatefulWidget {
  final DateTime shiftStartLocal;
  final int initialTargetMinutes;
  final Future<void> Function(int targetMinutes) onApplyTarget;

  const TargetPickerSheet({
    super.key,
    required this.shiftStartLocal,
    required this.initialTargetMinutes,
    required this.onApplyTarget,
  });

  static Future<void> show(
    BuildContext context, {
    required DateTime shiftStartLocal,
    required int initialTargetMinutes,
    required Future<void> Function(int targetMinutes) onApplyTarget,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => TargetPickerSheet(
        shiftStartLocal: shiftStartLocal,
        initialTargetMinutes: initialTargetMinutes,
        onApplyTarget: onApplyTarget,
      ),
    );
  }

  @override
  State<TargetPickerSheet> createState() => _TargetPickerSheetState();
}

class _TargetPickerSheetState extends State<TargetPickerSheet> {
  late int _targetMinutes;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _targetMinutes = widget.initialTargetMinutes.clamp(30, 720);
  }

  void _step(int delta) {
    setState(() {
      _targetMinutes = (_targetMinutes + delta).clamp(30, 720);
    });
  }

  Future<void> _apply(int mins) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await widget.onApplyTarget(mins);
      if (mounted) Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final endLocal = widget.shiftStartLocal.add(Duration(minutes: _targetMinutes));
    final snapOptions = computeClockSnapOptions(
      shiftStartLocal: widget.shiftStartLocal,
      nowLocal: DateTime.now(),
    );
    final bottomInset = MediaQuery.of(context).padding.bottom;

    return Container(
      padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + bottomInset),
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
          const SizedBox(height: 16),
          Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Shift Target',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: CobaltColors.textPrimary,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Adjust in 30m steps or snap cleanly',
                      style: TextStyle(
                        fontSize: 11,
                        color: CobaltColors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: CobaltColors.remote.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(CobaltRadii.sm),
                  border: Border.all(
                    color: CobaltColors.remote.withValues(alpha: 0.28),
                  ),
                ),
                child: Text(
                  'Ends ${CobaltFormat.formatTime(endLocal)}',
                  style: CobaltText.mono(
                    size: 12,
                    weight: FontWeight.w600,
                    color: CobaltColors.remoteSoft,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: CobaltColors.elevated,
              borderRadius: BorderRadius.circular(CobaltRadii.lg),
              border: Border.all(color: CobaltColors.hairline),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                _StepButton(label: '-30m', onTap: () => _step(-30)),
                Column(
                  children: [
                    Text(
                      CobaltFormat.formatHoursMinutes(_targetMinutes),
                      style: CobaltText.mono(
                        size: 24,
                        weight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    const Text(
                      'Target duration',
                      style: TextStyle(
                        fontSize: 11,
                        color: CobaltColors.textMuted,
                      ),
                    ),
                  ],
                ),
                _StepButton(label: '+30m', onTap: () => _step(30)),
              ],
            ),
          ),
          if (snapOptions.isNotEmpty) ...[
            const SizedBox(height: 12),
            for (final opt in snapOptions) ...[
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: _saving ? null : () => _apply(opt.targetMinutes),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: CobaltColors.planned.withValues(alpha: 0.14),
                    side: BorderSide(
                      color: CobaltColors.planned.withValues(alpha: 0.35),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(CobaltRadii.md),
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.bolt_rounded,
                            size: 16,
                            color: CobaltColors.plannedSoft,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            opt.label.split(' (').first,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: CobaltColors.plannedText,
                            ),
                          ),
                        ],
                      ),
                      Text(
                        '${CobaltFormat.formatHoursMinutes(opt.targetMinutes)} · ${CobaltFormat.formatTime(opt.endTime)}',
                        style: CobaltText.mono(
                          size: 12,
                          weight: FontWeight.w600,
                          color: CobaltColors.plannedSoft,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
            ],
          ],
          const SizedBox(height: 6),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _saving ? null : () => _apply(_targetMinutes),
              style: FilledButton.styleFrom(
                backgroundColor: CobaltColors.textPrimary,
                foregroundColor: CobaltColors.canvas,
                padding: const EdgeInsets.symmetric(vertical: 13),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(CobaltRadii.md),
                ),
              ),
              child: Text(
                _saving ? 'Saving…' : 'Apply Target',
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StepButton extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const _StepButton({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(CobaltRadii.md),
      onTap: onTap,
      child: Container(
        width: 52,
        height: 44,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: CobaltColors.surface,
          borderRadius: BorderRadius.circular(CobaltRadii.md),
          border: Border.all(color: CobaltColors.hairline),
        ),
        child: Text(
          label,
          style: CobaltText.mono(size: 13, weight: FontWeight.w600),
        ),
      ),
    );
  }
}
