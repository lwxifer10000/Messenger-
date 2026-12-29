import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/data/theme_language_prefs.dart';
import 'package:ripplo/ui/theme.dart';
import 'package:ripplo/ui/design_tokens.dart';
import 'package:shared_preferences/shared_preferences.dart';

// OKLab distance detects near-duplicate swatches even when their hex codes differ.
List<double> lab(Color c) {
  double lin(double v) =>
      v <= .04045 ? v / 12.92 : math.pow((v + .055) / 1.055, 2.4).toDouble();
  final r = lin(c.r), g = lin(c.g), b = lin(c.b);
  double root(double x) => math.pow(x, 1 / 3).toDouble();
  final l = root(.41222147 * r + .536332536 * g + .051445993 * b);
  final m = root(.211903498 * r + .680699545 * g + .107396957 * b);
  final s = root(.088302462 * r + .281718838 * g + .629978701 * b);
  return [
    .210454255 * l + .793617785 * m - .004072047 * s,
    1.977998495 * l - 2.428592205 * m + .45059371 * s,
    .025904037 * l + .782771766 * m - .808675766 * s,
  ];
}

void main() {
  test('all preset accents remain visually distinct', () {
    expect(kAccents, hasLength(31));
    for (final (i, hex) in kAccents.indexed) {
      final a = lab(hexColor(hex));
      for (final other in kAccents.take(i)) {
        final b = lab(hexColor(other));
        final d2 = List.generate(
          3,
          (n) => math.pow(a[n] - b[n], 2),
        ).reduce((x, y) => x + y);
        expect(
          math.sqrt(d2),
          greaterThanOrEqualTo(.1),
          reason: '$hex / $other',
        );
      }
    }
  });

  test('dark and light hex values match the spec', () {
    final d = RipploColors.resolve(light: false);
    expect(d.bg, hexColor('#1b1c20'));
    expect(d.surface, hexColor('#26282f'));
    expect(d.surface2, hexColor('#33353c'));
    expect(d.border, hexColor('#41434b'));
    expect(d.text, hexColor('#f4f4f6'));
    expect(d.text2, hexColor('#b9bac3'));
    expect(d.warn, hexColor('#f5b544'));
    expect(d.danger, hexColor('#ef5350'));
    expect(d.ok, hexColor('#3ecf8e'));
    expect(d.accent, hexColor('#4f9cf9'));
    final l = RipploColors.resolve(light: true);
    expect(l.bg, hexColor('#ffffff'));
    expect(l.surface, hexColor('#f5f6fa'));
    expect(l.surface2, hexColor('#e9ebf2'));
    expect(l.border, hexColor('#dfe1e9'));
    expect(l.text, hexColor('#111114'));
    expect(l.text2, hexColor('#6b6b73'));
    expect(l.warn, hexColor('#b7791f'));
    expect(l.danger, hexColor('#d32f2f'));
    expect(l.ok, hexColor('#1f9d63'));
  });

  test('Android text and action contrast match the composer', () {
    for (final light in [true, false]) {
      final c = RipploColors.resolve(light: light);
      expect(c.action, hexColor('#315cf5'));
      expect(c.onAction, kOnAccentWhite);
      expect(
        1.05 / (accentLuminance(c.action) + .05),
        greaterThanOrEqualTo(4.5),
      );
      expect(buildTheme(c).textTheme.bodyMedium!.fontFamily, 'sans-serif');
      expect(RipploText.chatBody.fontSize, 16);
      expect(RipploText.chatBody.height, 22 / 16);
      final custom = RipploColors.resolve(
        light: light,
        accent: hexColor('#1e3a8a'),
      );
      expect(custom.action, custom.accent);
    }
  });

  test('Signal Android text roles retain sizes, weights and line heights', () {
    final text = buildTheme(RipploColors.resolve(light: false)).textTheme;
    for (final (style, size, line, weight, tracking) in [
      (text.headlineMedium!, 28, 36, FontWeight.w400, 0.0),
      (text.titleLarge!, 22, 28, FontWeight.w400, 0.0),
      (text.titleMedium!, 18, 24, FontWeight.w500, .0125),
      (text.titleSmall!, 16, 22, FontWeight.w500, .0125),
      (text.bodyLarge!, 16, 22, FontWeight.w400, .0125),
      (text.bodyMedium!, 14, 20, FontWeight.w400, .0107),
      (text.bodySmall!, 13, 16, FontWeight.w400, .0192),
      (text.labelLarge!, 14, 20, FontWeight.w500, .0107),
      (text.labelMedium!, 13, 16, FontWeight.w500, .0192),
      (text.labelSmall!, 12, 16, FontWeight.w500, .025),
    ]) {
      expect(style.fontFamily, 'sans-serif');
      expect(style.fontSize, size);
      expect(style.height! * style.fontSize!, closeTo(line, .0001));
      expect(style.fontWeight, weight);
      expect(style.letterSpacing, tracking);
    }
    expect(RipploText.listName, RipploText.titleSmall);
    expect(RipploText.listPrev, RipploText.bodyMedium);
    expect(RipploText.btn, RipploText.labelLarge);
    expect(RipploText.mono(RipploText.body).fontFamily, 'monospace');
  });

  test('derived colours', () {
    final c = RipploColors.resolve(
      light: false,
      accent: hexColor('#1e3a8a'),
      gradient: hexColor('#5b2ea6'),
    );
    expect(c.accentSoft.a, closeTo(.16, 1e-3));
    expect(c.tabBg.a, closeTo(.82, 1e-3));
    expect(c.glowStart.a, closeTo(.55, 1e-3));
    expect(c.glowEnd.toARGB32(), 0x005B2EA6);
    expect(RipploColors.resolve(light: false).glow.a, 0);
    expect(kScrim.toARGB32(), 0x8C000000);
  });

  test('on-accent rule with 0.0556', () {
    expect(kAccents.toSet(), hasLength(31));
    for (final a in kAccents) {
      for (final light in [true, false]) {
        final colors = RipploColors.resolve(light: light, accent: hexColor(a));
        final ink = colors.onAction.computeLuminance();
        final bg = colors.action.computeLuminance();
        expect(
          bg > ink ? (bg + .05) / (ink + .05) : (ink + .05) / (bg + .05),
          greaterThanOrEqualTo(4.5),
          reason: a,
        );
      }
      const darkFills = {'#d6173f', '#3455ed', '#6033c3'};
      expect(onAccentFor(hexColor(a)), darkFills.contains(a) ? kOnAccentWhite : kOnAccentDark, reason: a);
    }
    expect(onAccentFor(hexColor('#1e3a8a')), kOnAccentWhite);
    expect(onAccentFor(hexColor('#000000')), kOnAccentWhite);
    expect(onAccentFor(hexColor('#ffffff')), kOnAccentDark);
    expect(accentLuminance(hexColor('#4f9cf9')), closeTo(.32, .02));
    expect(accentLuminance(hexColor('#1e3a8a')), closeTo(.05, .02));
  });

  test('on-accent cut at luminance 0.1916', () {
    int grey(int v) => 0xFF000000 | (v << 16) | (v << 8) | v;
    int lastWhite = -1;
    for (var v = 0; v < 256; v++) {
      if (onAccentFor(Color(grey(v))) == kOnAccentWhite) lastWhite = v;
    }
    expect(accentLuminance(Color(grey(lastWhite))), lessThanOrEqualTo(.1916));
    expect(accentLuminance(Color(grey(lastWhite + 1))), greaterThan(.1916));
  });

  test('prefs load never throws and theme round trips', () async {
    SharedPreferences.setMockInitialValues({themeKey: '{not json'});
    final bad = await ThemeController.load(await Prefs.load());
    expect(bad.mode, 'system');
    expect(bad.accent, '#4f9cf9');
    SharedPreferences.setMockInitialValues({themeKey: '5'});
    expect((await Prefs.load()).theme, isEmpty);
    SharedPreferences.setMockInitialValues({});
    final c = await ThemeController.load();
    c.setMode('light');
    c.setAccent('#22C55E');
    await Future<void>.delayed(Duration.zero);
    SharedPreferences.setMockInitialValues({
      themeKey: '{"mode":"light","accent":"#22c55e","gradient":"#5b2ea6"}',
    });
    final r = await ThemeController.load(await Prefs.load());
    expect((r.mode, r.accent, r.gradient), ('light', '#22c55e', '#5b2ea6'));
  });
}
