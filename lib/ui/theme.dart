import 'components/scene_background.dart';
import 'package:material_ui/material_ui.dart';

import 'design_tokens.dart';
import '../data/theme_language_prefs.dart';

const List<String> kAccents = [
  '#22c55e',
  '#b3e322',
  '#14b8a6',
  '#42e0ff',
  '#4f9cf9',
  '#905dff',
  '#e459dd',
  '#f6327a',
  '#ea6a5f',
  '#ff8a17',
  '#ffe142',
  '#80f9bc',
  '#c598ff',
  '#ffafe4',
  '#0087ac',
  '#928c14',
  '#b3754b',
  '#ffc28c',
  '#939ba9',
  '#d9e5ee',
  '#eab95b',
  '#e49486',
  '#ae658e',
  '#8271b9',
  '#dc2453',
  '#f65c27',
  '#bece69',
  '#00966f',
  '#00c6de',
  '#3455ed',
  '#6134c9',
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
    this.textPercent = 100,
    this.accent = '#4f9cf9',
    this.gradient = '',
    this.art,
  });

  int textPercent;
  static const sizes = {100, 110, 120, 140};
  void setTextPercent(int v) {
    if (sizes.contains(v)) _set(() => textPercent = v);
  }

  String mode;
  String accent;
  String gradient;
  BackdropArt? art;

  static Future<ThemeController> load([Prefs? prefs]) async {
    final p = prefs ?? await Prefs.load();
    final m = p.theme['mode'];
    final size = p.theme['minTextPercent'];
    final a = p.theme['accent'];
    final g = p.theme['gradient'];
    return ThemeController(
      textPercent: size is int && sizes.contains(size) ? size : 100,
      art: BackdropArt.values
          .where((item) => item.name == p.theme['art'])
          .firstOrNull,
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
    art: art,
    gradient: art != null || gradient.isEmpty || mode == 'amoled'
        ? null
        : hexColor(gradient),
  );

  ThemeData get themeData => buildTheme(colors);

  void setMode(String v) => _set(() => mode = v);
  void setAccent(String hex) => _set(() => accent = hex.toLowerCase());
  void setGradient(String hex) => _set(() {
    art = null;
    gradient = hex.toLowerCase();
  });
  void setArt(BackdropArt value) => _set(() {
    art = value;
    gradient = '';
  });

  void _set(void Function() f) {
    f();
    Prefs.saveTheme({
      'mode': mode,
      if (textPercent != 100) 'minTextPercent': textPercent,
      'accent': accent,
      'gradient': gradient,
      if (art != null) 'art': art!.name,
    });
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
    dividerTheme: DividerThemeData(color: c.divider, thickness: .5, space: 1),
    dialogTheme: DialogThemeData(
      backgroundColor: c.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: c.surface,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(kRadiusSheet)),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: c.surface,
      elevation: 1,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kRadiusCard),
      ),
    ),
    brightness: c.light ? Brightness.light : Brightness.dark,
    scaffoldBackgroundColor: c.bg,
    canvasColor: c.bg,
    splashFactory: NoSplash.splashFactory,
    highlightColor: c.text.withValues(alpha: .065),
    hoverColor: c.text.withValues(alpha: .04),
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
