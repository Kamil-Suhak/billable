import 'package:flutter/material.dart';
import '../theme/cobalt_tokens.dart';

/// Option descriptor for [CobaltSegmented].
class CobaltSegmentOption<T> {
  final T value;
  final String label;
  final Color? activeColor;
  final Color? activeTextColor;
  final bool showDot;

  const CobaltSegmentOption({
    required this.value,
    required this.label,
    this.activeColor,
    this.activeTextColor,
    this.showDot = false,
  });
}

/// Reusable segmented pill control used for Live/Demo, Remote/Office, and DOCX/XLSX selectors.
class CobaltSegmented<T> extends StatelessWidget {
  final List<CobaltSegmentOption<T>> options;
  final T selected;
  final ValueChanged<T> onChanged;
  final double radius;
  final Color? backgroundColor;
  final EdgeInsetsGeometry itemPadding;

  const CobaltSegmented({
    super.key,
    required this.options,
    required this.selected,
    required this.onChanged,
    this.radius = CobaltRadii.md,
    this.backgroundColor,
    this.itemPadding = const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: backgroundColor ?? CobaltColors.surface.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: CobaltColors.hairline),
      ),
      child: Row(
        children: [
          for (var i = 0; i < options.length; i++) ...[
            if (i > 0) const SizedBox(width: 4),
            Expanded(
              child: _SegmentItem<T>(
                option: options[i],
                isSelected: options[i].value == selected,
                radius: (radius - 3).clamp(6, 18),
                padding: itemPadding,
                onTap: () => onChanged(options[i].value),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SegmentItem<T> extends StatelessWidget {
  final CobaltSegmentOption<T> option;
  final bool isSelected;
  final double radius;
  final EdgeInsetsGeometry padding;
  final VoidCallback onTap;

  const _SegmentItem({
    required this.option,
    required this.isSelected,
    required this.radius,
    required this.padding,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final accent = option.activeColor ?? Colors.white;
    final bg = isSelected
        ? (option.activeColor != null
            ? accent.withValues(alpha: 0.16)
            : Colors.white.withValues(alpha: 0.10))
        : Colors.transparent;
    final border = isSelected
        ? (option.activeColor != null
            ? accent.withValues(alpha: 0.35)
            : Colors.white.withValues(alpha: 0.10))
        : Colors.transparent;
    final fg = isSelected
        ? (option.activeTextColor ?? CobaltColors.textPrimary)
        : CobaltColors.textMuted;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(radius),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: padding,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(color: border),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (option.showDot) ...[
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: isSelected
                        ? (option.activeColor ?? CobaltColors.textPrimary)
                        : const Color(0xFF52525B),
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
              ],
              Flexible(
                child: Text(
                  option.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: fg,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
