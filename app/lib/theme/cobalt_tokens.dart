import 'package:flutter/material.dart';

/// Canonical Cobalt design tokens matching the approved mockup 1:1.
///
/// Strict non-overlapping Color Grammar:
/// - [remote] (Emerald): Remote shifts (solid logged)
/// - [office] (Amber): Office shifts (solid logged, dashed tint planned) & active contracts
/// - [planned] (Indigo): Planned / forecast hours & Demo mode badge
/// - [completedLight] (Silver): Completed total on Monthly Progress bar
/// - [danger] (Red): Clock Out action & Holiday indicators
class CobaltColors {
  CobaltColors._();

  static const Color canvas = Color(0xFF09090B);
  static const Color surface = Color(0xFF111114);
  static const Color elevated = Color(0xFF18181B);
  static const Color inset = Color(0x6B000000); // ~42% black
  static const Color headerGlass = Color(0x5C09090B); // ~36% canvas
  static const Color navGlass = Color(0x7809090B); // ~47% canvas

  static const Color hairline = Color(0x14FFFFFF); // white 8%
  static const Color hairlineSubtle = Color(0x0DFFFFFF); // white 5%
  static const Color hairlineStrong = Color(0x28FFFFFF); // white 16%

  static const Color textPrimary = Color(0xFFF4F4F5); // zinc-100
  static const Color textSecondary = Color(0xFFD4D4D8); // zinc-300
  static const Color textMuted = Color(0xFFA1A1AA); // zinc-400
  static const Color textDim = Color(0xFF71717A); // zinc-500

  // Semantic accents
  static const Color remote = Color(0xFF10B981); // emerald-500
  static const Color remoteSoft = Color(0xFF34D399); // emerald-400
  static const Color office = Color(0xFFF59E0B); // amber-500
  static const Color officeSoft = Color(0xFFFBBF24); // amber-400
  static const Color officeText = Color(0xFFFCD34D); // amber-300
  static const Color planned = Color(0xFF818CF8); // indigo-400
  static const Color plannedSoft = Color(0xFFA5B4FC); // indigo-300
  static const Color plannedText = Color(0xFFC7D2FE); // indigo-200
  static const Color completedStart = Color(0xD9A1A1AA);
  static const Color completedEnd = Color(0xFAF4F4F5);
  static const Color danger = Color(0xFFEF4444); // red-500
  static const Color dangerSoft = Color(0xFFF87171); // red-400

  // Monogram canvas (matches SVG asset)
  static const Color logoDial = Color(0xFF07090D);
  static const Color logoRing = Color(0xFF1E293B);
  static const Color logoTick = Color(0xFF64748B);
  static const Color logoStem = Color(0xFFF3F6FA);
}

class CobaltRadii {
  CobaltRadii._();

  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double xxl = 24;
  static const double hero = 28;
  static const double pill = 999;
}

class CobaltSpacing {
  CobaltSpacing._();

  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double page = 16;
  static const double card = 16;
  static const double hero = 20;
  static const double section = 14;
}
