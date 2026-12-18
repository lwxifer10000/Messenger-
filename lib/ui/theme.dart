import 'package:material_ui/material_ui.dart';

import 'design_tokens.dart';
import '../data/theme_language_prefs.dart';

const List<String> kAccents = [
  '#22c55e',
  '#9dce48',
  '#5bdda7',
  '#14b8a6',
  '#23bfd5',
  '#62caff',
  '#4f9cf9',
  '#8395ff',
  '#a78bfa',
  '#c583fc',
  '#e467b0',
  '#f77993',
  '#ea6a5f',
  '#ff9569',
  '#e67e22',
  '#f9bb45',
  '#f7d866',
  '#c7997b',
  '#9ca3af',
  '#87acbf',
];
const List<String> kGradients = [
  '',
  '#5b2ea6',
  '#1e3a8a',
  '#0f5257',
  '#7a1f4f',
  '#6b3a0a',
  '#3d4552',
];
const List<String> kThemeModes = ['system', 'light', 'dark', 'amoled'];

final RegExp _hex6 = RegExp(r'^#[0-9a-fA-F]{6}$');

class ThemeController extends ChangeNotifier with WidgetsBindingObserver {
  ThemeController({
    this.mode = 'system',
    this.accent = '#4f9cf9',
    this.gradient = '',
  });

  String mode;
  String accent;
  String gradient;

  static Future<ThemeController> load([Prefs? prefs]) async {
    final p = prefs ?? await Prefs.load();
    final m = p.theme['mode'];
    final a = p.theme['accent'];
    final g = p.theme['gradient'];
    return ThemeController(
      mode: m is String && kThemeModes.contains(m) ? m : 'system',
      accent: a is String && _hex6.hasMatch(a) ? a.toLowerCase() : '#4f9cf9',
      gradient: g is String && _hex6.hasMatch(g) ? g.toLowerCase() : '',
    );
  }

  void attach() => WidgetsBinding.instance.addObserver(this);

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangePlatformBrightness() => notifyListeners();

  bool get isLight {
    if (mode == 'light') return true;
    if (mode == 'dark' || mode == 'amoled') return false;
    return WidgetsBinding.instance.platformDispatcher.platformBrightness ==
        Brightness.light;
  }

  RipploColors get colors => RipploColors.resolve(
    light: isLight,
    amoled: mode == 'amoled',
    accent: hexColor(accent),
    gradient: gradient.isEmpty || mode == 'amoled' ? null : hexColor(gradient),
  );

  ThemeData get themeData => buildTheme(colors);

  void setMode(String v) => _set(() => mode = v);
  void setAccent(String hex) => _set(() => accent = hex.toLowerCase());
  void setGradient(String hex) => _set(() => gradient = hex.toLowerCase());

  void _set(void Function() f) {
    f();
    Prefs.saveTheme({'mode': mode, 'accent': accent, 'gradient': gradient});
    notifyListeners();
  }
}

ThemeData buildTheme(RipploColors c) {
  final family = debugFontFamily ?? 'sans-serif';
  TextStyle android(TextStyle style) =>
      style.copyWith(fontFamily: family, color: c.text);
  return ThemeData(
    useMaterial3: true,
    fontFamily: family,
    fontFamilyFallback: const ['Roboto'],
    popupMenuTheme: PopupMenuThemeData(
      color: c.surface,
      elevation: 3,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kRadiusCard),
      ),
    ),
    brightness: c.light ? Brightness.light : Brightness.dark,
    scaffoldBackgroundColor: c.bg,
    canvasColor: c.bg,
    splashFactory: NoSplash.splashFactory,
    highlightColor: const Color(0x00000000),
    hoverColor: const Color(0x00000000),
    colorScheme: ColorScheme(
      brightness: c.light ? Brightness.light : Brightness.dark,
      primary: c.action,
      onPrimary: c.onAction,
      secondary: c.accent,
      onSecondary: c.onAccent,
      error: c.danger,
      onError: const Color(0xFFFFFFFF),
      surface: c.surface,
      onSurface: c.text,
    ),
    textTheme: TextTheme(
      headlineLarge: android(RipploText.headlineLarge),
      headlineMedium: android(RipploText.headlineMedium),
      titleLarge: android(RipploText.titleLarge),
      titleMedium: android(RipploText.titleMedium),
      titleSmall: android(RipploText.titleSmall),
      bodyLarge: android(RipploText.bodyLarge),
      bodyMedium: android(RipploText.bodyMedium),
      bodySmall: android(RipploText.bodySmall),
      labelLarge: android(RipploText.labelLarge),
      labelMedium: android(RipploText.labelMedium),
      labelSmall: android(RipploText.labelSmall),
    ),
    extensions: [c],
  );
}
