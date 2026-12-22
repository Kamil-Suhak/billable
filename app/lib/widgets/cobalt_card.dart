import 'dart:ui';
import 'package:flutter/material.dart';
import '../theme/cobalt_tokens.dart';

/// Translucent frosted glass container with a 1px hairline border matching the Cobalt mockup.
class CobaltCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final Color? color;
  final Color? borderColor;
  final double blurSigma;
  final bool clip;

  const CobaltCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(CobaltSpacing.card),
    this.radius = CobaltRadii.xl,
    this.color,
    this.borderColor,
    this.blurSigma = 12,
    this.clip = true,
  });

  @override
  Widget build(BuildContext context) {
    final borderRadius = BorderRadius.circular(radius);
    final inner = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: color ?? CobaltColors.surface.withValues(alpha: 0.65),
        borderRadius: borderRadius,
        border: Border.all(color: borderColor ?? CobaltColors.hairline),
      ),
      child: child,
    );

    if (!clip) return inner;
    return ClipRRect(
      borderRadius: borderRadius,
      child: blurSigma > 0
          ? BackdropFilter(
              filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
              child: inner,
            )
          : inner,
    );
  }
}

/// Interactive Cobalt card with clean ink ripple feedback.
class CobaltTapCard extends StatelessWidget {
  final Widget child;
  final VoidCallback onTap;
  final EdgeInsetsGeometry padding;
  final double radius;
  final Color? color;
  final Color? borderColor;

  const CobaltTapCard({
    super.key,
    required this.child,
    required this.onTap,
    this.padding = const EdgeInsets.all(CobaltSpacing.card),
    this.radius = CobaltRadii.xl,
    this.color,
    this.borderColor,
  });

  @override
  Widget build(BuildContext context) {
    final br = BorderRadius.circular(radius);
    return CobaltCard(
      padding: EdgeInsets.zero,
      radius: radius,
      color: color,
      borderColor: borderColor,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: br,
          onTap: onTap,
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}
