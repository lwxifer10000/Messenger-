import 'components/scene_background.dart';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

Color hexColor(String hex) {
  final h = hex.startsWith('#') ? hex.substring(1) : hex;
  final full = h.length == 3 ? h.split('').map((c) => c + c).join() : h;
  return Color(0xFF000000 | int.parse(full, radix: 16));
}

double accentLuminance(Color c) {
  final argb = c.toARGB32();
  double lin(int v) {
    final s = v / 255;
    return s <= 0.03928
        ? s / 12.92
        : math.pow((s + 0.055) / 1.055, 2.4).toDouble();
  }

  return 0.2126 * lin((argb >> 16) & 0xff) +
      0.7152 * lin((argb >> 8) & 0xff) +
      0.0722 * lin(argb & 0xff);
}

const Color kOnAccentWhite = Color(0xFFFFFFFF);
const Color kOnAccentDark = Color(0xFF111111);

Color onAccentFor(Color accent) {
  final l = accentLuminance(accent);
  return 1.05 / (l + 0.05) >= (l + 0.05) / 0.0556
      ? kOnAccentWhite
      : kOnAccentDark;
}

String? debugFontFamily;

@immutable
class RipploColors extends ThemeExtension<RipploColors> {
  const RipploColors({
    required this.bg,
    required this.surface,
    required this.surface2,
    required this.border,
    required this.text,
    required this.text2,
    required this.warn,
    required this.danger,
    required this.ok,
    required this.accent,
    required this.onAccent,
    required this.glow,
    this.art,
    required this.accentSoft,
    required this.tabBg,
    required this.light,
  });

  final BackdropArt? art;
  final Color bg,
      surface,
      surface2,
      border,
      text,
      text2,
      warn,
      danger,
      ok,
      accent,
      onAccent,
      glow,
      accentSoft,
      tabBg;
  final bool light;

  static const Color darkBg = Color(0xFF1B1C20);
  static const Color darkSurface = Color(0xFF26282F);
  static const Color darkSurface2 = Color(0xFF33353C);
  static const Color darkBorder = Color(0xFF41434B);
  static const Color darkText = Color(0xFFF4F4F6);
  static const Color darkText2 = Color(0xFFB9BAC3);
  static const Color darkWarn = Color(0xFFF5B544);
  static const Color darkDanger = Color(0xFFEF5350);
  static const Color darkOk = Color(0xFF3ECF8E);

  static const Color lightBg = Color(0xFFFFFFFF);
  static const Color lightSurface = Color(0xFFF5F6FA);
  static const Color lightSurface2 = Color(0xFFE9EBF2);
  static const Color lightBorder = Color(0xFFDFE1E9);
  static const Color lightText = Color(0xFF111114);
  static const Color lightText2 = Color(0xFF6B6B73);
  static const Color lightWarn = Color(0xFFB7791F);
  static const Color lightDanger = Color(0xFFD32F2F);
  static const Color lightOk = Color(0xFF1F9D63);

  static const Color defaultAccent = Color(0xFF4F9CF9);

  static RipploColors resolve({
    required bool light,
    bool amoled = false,
    Color accent = defaultAccent,
    Color? gradient,
    BackdropArt? art,
  }) {
    final surface = light
        ? lightSurface
        : amoled
        ? const Color(0xff111215)
        : darkSurface;
    return RipploColors(
      light: light,
      bg: light
          ? lightBg
          : amoled
          ? const Color(0xff000000)
          : darkBg,
      surface: surface,
      surface2: light
          ? lightSurface2
          : amoled
          ? const Color(0xff202126)
          : darkSurface2,
      border: light ? lightBorder : darkBorder,
      text: light ? lightText : darkText,
      text2: light ? lightText2 : darkText2,
      warn: light ? lightWarn : darkWarn,
      danger: light ? lightDanger : darkDanger,
      ok: light ? lightOk : darkOk,
      accent: accent,
      onAccent: onAccentFor(accent),
      art: art,
      glow: gradient ?? const Color(0x00000000),
      accentSoft: accent.withValues(alpha: .16),
      tabBg: surface.withValues(alpha: .82),
    );
  }

  // Keep the lighter blue for links. Use the same high-contrast fill for
  // primary actions, outgoing bubbles and the composer.
  Color get action =>
      accent == defaultAccent ? const Color(0xff315cf5) : accent;
  Color get onAction => accent == defaultAccent ? kOnAccentWhite : onAccent;
  // Preserve the selected fill. Adjust only foreground ink on neutral surfaces.
  Color get actionText {
    final ink = light && accent == defaultAccent ? action : accent;
    final base = surface.computeLuminance();
    for (var i = 0; i <= 10; i++) {
      final candidate = Color.lerp(ink, text, i / 10)!;
      final l = candidate.computeLuminance();
      if ((math.max(l, base) + .05) / (math.min(l, base) + .05) >= 4.5) {
        return candidate;
      }
    }
    return text;
  }

  Color get divider => border.withValues(alpha: .5);
  Border get outline => Border.all(color: divider, width: kBorderWidth);

  /// Use an outside hairline so changing states never moves content.
  Border hairline([Color? ink]) => Border.all(
    color: ink ?? text.withValues(alpha: light ? .085 : .065),
    width: .65,
    strokeAlign: BorderSide.strokeAlignOutside,
  );

  BoxDecoration panel({
    double radius = kRadiusCard,
    bool floating = false,
    bool featured = false,
    Color? edge,
  }) {
    return BoxDecoration(
      color: surface,
      gradient: featured
          ? LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color.alphaBlend(
                  accent.withValues(alpha: light ? .095 : .14),
                  surface,
                ),
                surface,
              ],
            )
          : null,
      borderRadius: BorderRadius.circular(radius),
      border: edge != null
          ? Border.all(color: edge)
          : floating || featured
          ? hairline()
          : null,
      boxShadow: floating
          ? [
              BoxShadow(
                color: const Color(
                  0xff000000,
                ).withValues(alpha: light ? .09 : .19),
                blurRadius: 16,
                offset: const Offset(0, 4),
              ),
            ]
          : null,
    );
  }

  /// A small amount of light at the top leaves the selected fill dominant.
  BoxDecoration control(
    Color fill, {
    required double radius,
    bool primary = false,
    bool destructive = false,
  }) => BoxDecoration(
    borderRadius: BorderRadius.circular(radius),
    color: fill,
    gradient: primary
        ? LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color.lerp(fill, onAction, .045)!, fill],
          )
        : null,
    border: hairline(
      destructive
          ? danger.withValues(alpha: .38)
          : primary
          ? onAction.withValues(alpha: .15)
          : null,
    ),
  );

  BoxDecoration field({bool focused = false}) => BoxDecoration(
    color: surface,
    border: Border.all(
      color: focused ? actionText : text.withValues(alpha: .085),
      width: kBorderWidth,
    ),
    borderRadius: BorderRadius.circular(kRadiusField),
  );

  BoxDecoration choice({
    required bool selected,
    bool pressed = false,
    double radius = kRadiusButton,
  }) {
    final fill = selected ? action : surface;
    final ink = selected ? onAction : text;
    return BoxDecoration(
      color: pressed ? Color.lerp(fill, ink, .10) : fill,
      borderRadius: BorderRadius.circular(radius),
      border: hairline(selected ? onAction.withValues(alpha: .14) : null),
    );
  }

  Color get glowStart => glow.withValues(alpha: glow.a * .55);
  Color get glowEnd => glow.withValues(alpha: 0);

  LinearGradient get pageGradient => LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [glowStart, glowEnd],
  );

  SystemUiOverlayStyle get overlayStyle => SystemUiOverlayStyle(
    statusBarColor: const Color(0x00000000),
    systemNavigationBarColor: bg,
    statusBarIconBrightness: light ? Brightness.dark : Brightness.light,
    statusBarBrightness: light ? Brightness.light : Brightness.dark,
    systemNavigationBarIconBrightness: light
        ? Brightness.dark
        : Brightness.light,
  );

  @override
  RipploColors copyWith({
    Color? bg,
    Color? surface,
    Color? surface2,
    Color? border,
    Color? text,
    Color? text2,
    Color? warn,
    Color? danger,
    Color? ok,
    Color? accent,
    Color? onAccent,
    Color? glow,
    Color? accentSoft,
    Color? tabBg,
    bool? light,
  }) => RipploColors(
    bg: bg ?? this.bg,
    surface: surface ?? this.surface,
    surface2: surface2 ?? this.surface2,
    border: border ?? this.border,
    text: text ?? this.text,
    text2: text2 ?? this.text2,
    warn: warn ?? this.warn,
    danger: danger ?? this.danger,
    ok: ok ?? this.ok,
    accent: accent ?? this.accent,
    onAccent: onAccent ?? this.onAccent,
    art: art,
    glow: glow ?? this.glow,
    accentSoft: accentSoft ?? this.accentSoft,
    tabBg: tabBg ?? this.tabBg,
    light: light ?? this.light,
  );

  @override
  RipploColors lerp(ThemeExtension<RipploColors>? other, double t) {
    if (other is! RipploColors) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return RipploColors(
      bg: l(bg, other.bg),
      surface: l(surface, other.surface),
      surface2: l(surface2, other.surface2),
      border: l(border, other.border),
      text: l(text, other.text),
      text2: l(text2, other.text2),
      warn: l(warn, other.warn),
      danger: l(danger, other.danger),
      ok: l(ok, other.ok),
      accent: l(accent, other.accent),
      onAccent: l(onAccent, other.onAccent),
      art: t < .5 ? art : other.art,
      glow: l(glow, other.glow),
      accentSoft: l(accentSoft, other.accentSoft),
      tabBg: l(tabBg, other.tabBg),
      light: t < .5 ? light : other.light,
    );
  }
}

extension RipploContext on BuildContext {
  RipploColors get rc => Theme.of(this).extension<RipploColors>()!;
}

const double kRadiusPill = 999;
const double kRadiusSheet = 28;
const double kRadiusToast = 20;
const double kRadiusCard = 18;
const double kRadiusField = 16;
const double kRadiusListRow = 16;

const double kPagePadX = 16;
const double kPageTop = 8;
const double kPageBottomReserve = 110;
const double kTabBarBottom = 12;
const double kToastBottom = 90;
const double kSheetPad = 16;
const double kSheetMaxWidth = 560;
const double kSheetMaxHeightFraction = .92;
const double kToastMaxWidth = 420;
const double kToastMaxWidthFraction = .92;
const double kCenterTextMaxWidth = 340;
const double kGlowHeight = 340;
const double kTabBarBlur = 7;

const double kHdrMin = 52;
const double kIconBtn = 48;
const double kRadiusButton = 16;
const double kBtnMin = 48;
const double kBtnPadX = 16;
const double kBtnGap = 8;
const double kBtnSmMin = 40;
const double kBtnSmPadX = 12;
const double kCardMarginBottom = 12;
const double kRowMin = 48;
const double kRowPadY = 6;
const double kRowPadX = 12;
const double kRowGap = 12;
const double kPad = 12;
const double kChipPadX = 8;
const double kChipPadY = 2;
const double kChipGap = 4;
const double kSegPad = 3;
const double kSegBtnMin = 42;
const double kSwatchGap = 0;
const double kSwatchSize = 30;
const double kSwatchRingInner = 3;
const double kSwatchRingOuter = 5;
const double kSwitchW = 48;
const double kSwitchH = 28;
const double kSwitchKnob = 22;
const double kSwitchInset = 3;
const double kSwitchTravel = 20;
const double kFieldMin = 48;
const double kFieldPadX = 16;
const double kListRowMin = 68;
const double kListRowPadY = 8;
const double kListRowPadX = 0;
const double kListRowGap = 12;
const double kBadgeMin = 20;
const double kBadgePadX = 6;
const double kDotSize = 9;
const double kDotTop = 4;
const double kDotRight = 8;
const double kTabBarPad = 4;
const double kTabBarGap = 4;
const double kTabPadY = 12;
const double kTabPadX = 12;
const double kTabGap = 6;
const double kToastPadY = 12;
const double kToastPadX = 20;
const double kCenterPad = 24;
const double kCenterGap = 16;
const double kEmptyPadY = 32;
const double kEmptyPadX = 16;
const double kIconSize = 24;
const double kIconStroke = 1.75;
const double kIconFrameSize = 32;
const double kIconFrameRadius = 11;
const double kIconFrameGlyph = 20;

const double kBorderWidth = 1;
const double kFocusOutline = 2;
const double kFocusOutlineOffset = 2;
const double kDisabledOpacity = .5;

const Color kScrim = Color(0x8C000000);
const List<BoxShadow> kToastShadow = [
  BoxShadow(color: Color(0x59000000), offset: Offset(0, 6), blurRadius: 24),
];

List<BoxShadow> swatchRing(RipploColors c) => [
  BoxShadow(color: c.text, spreadRadius: kSwatchRingOuter),
  BoxShadow(color: c.surface, spreadRadius: kSwatchRingInner),
];

const List<Color> kRainbow = [
  Color(0xFFFF0000),
  Color(0xFFFFFF00),
  Color(0xFF00FF00),
  Color(0xFF00FFFF),
  Color(0xFF0000FF),
  Color(0xFFFF00FF),
  Color(0xFFFF0000),
];

const Duration kSpinDuration = Duration(seconds: 1);
const Curve kSpinCurve = Curves.linear;
const Duration kMotion = Duration(milliseconds: 180);
const Curve kMotionCurve = Curves.easeOutCubic;
const double kMotionSlide = 0.04;
const double kPressScale = 0.97;
const double kSheetSlide = 0.12;
const double kToastSlide = 12;
const Duration kSwitchDuration = kMotion;
const Curve kSwitchCurve = kMotionCurve;

Duration motion(BuildContext context, Duration d) =>
    MediaQuery.disableAnimationsOf(context) ? Duration.zero : d;

String get kMonoFamily => 'monospace';

class RipploText {
  static const TextLeadingDistribution _even = TextLeadingDistribution.even;

  // Signal Android's type scale (SignalTheme.kt). Units follow the system
  // text scale. Keep body, title and label roles separate even at equal sizes.
  static const headlineLarge = TextStyle(
    fontSize: 32,
    height: 40 / 32,
    fontWeight: FontWeight.w400,
    letterSpacing: 0,
    leadingDistribution: _even,
  );
  static const headlineMedium = TextStyle(
    fontSize: 28,
    height: 36 / 28,
    fontWeight: FontWeight.w400,
    letterSpacing: 0,
    leadingDistribution: _even,
  );
  static const titleLarge = TextStyle(
    fontSize: 22,
    height: 28 / 22,
    fontWeight: FontWeight.w400,
    letterSpacing: 0,
    leadingDistribution: _even,
  );
  static const titleMedium = TextStyle(
    fontSize: 18,
    height: 24 / 18,
    fontWeight: FontWeight.w500,
    letterSpacing: .0125,
    leadingDistribution: _even,
  );
  static const titleSmall = TextStyle(
    fontSize: 16,
    height: 22 / 16,
    fontWeight: FontWeight.w500,
    letterSpacing: .0125,
    leadingDistribution: _even,
  );
  static const bodyLarge = TextStyle(
    fontSize: 16,
    height: 22 / 16,
    fontWeight: FontWeight.w400,
    letterSpacing: .0125,
    leadingDistribution: _even,
  );
  static const bodyMedium = TextStyle(
    fontSize: 14,
    height: 20 / 14,
    fontWeight: FontWeight.w400,
    letterSpacing: .0107,
    leadingDistribution: _even,
  );
  static const bodySmall = TextStyle(
    fontSize: 13,
    height: 16 / 13,
    fontWeight: FontWeight.w400,
    letterSpacing: .0192,
    leadingDistribution: _even,
  );
  static const labelLarge = TextStyle(
    fontSize: 14,
    height: 20 / 14,
    fontWeight: FontWeight.w500,
    letterSpacing: .0107,
    leadingDistribution: _even,
  );
  static const labelMedium = TextStyle(
    fontSize: 13,
    height: 16 / 13,
    fontWeight: FontWeight.w500,
    letterSpacing: .0192,
    leadingDistribution: _even,
  );
  static const labelSmall = TextStyle(
    fontSize: 12,
    height: 16 / 12,
    fontWeight: FontWeight.w500,
    letterSpacing: .025,
    leadingDistribution: _even,
  );
  static const caption = TextStyle(
    fontSize: 12,
    height: 16 / 12,
    fontWeight: FontWeight.w400,
    letterSpacing: .025,
    leadingDistribution: _even,
  );

  static const chatBody = bodyLarge;
  static const body = bodyLarge;
  static const h1 = headlineMedium;
  static const sheetTitle = titleLarge;
  static const sub = caption;
  static const btn = labelLarge;
  static const btnSm = labelMedium;
  static const section = labelMedium;
  static const rowLabel = titleSmall;
  static const rowHint = bodyMedium;
  static const rowVal = bodyMedium;
  static const chip = labelSmall;
  static const seg = bodyMedium;
  static const segOn = labelLarge;
  static const listName = titleSmall;
  static const listPrev = bodyMedium;
  static const listMeta = caption;
  static const badge = labelSmall;
  static const tab = labelMedium;
  static const toast = bodyMedium;

  static TextStyle mono(TextStyle base) => base.copyWith(
    fontFamily: kMonoFamily,
    fontFamilyFallback: const ['ui-monospace', 'SF Mono', 'Menlo', 'monospace'],
  );
}
