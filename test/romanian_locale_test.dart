import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/data/theme_language_prefs.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/backup_card.dart';
import 'package:ripplo/ui/views/chat_list_view.dart';
import 'package:ripplo/ui/views/conversation_view.dart';

void main() {
  testWidgets('Romanian follows the system unless English was selected', (
    tester,
  ) async {
    final platform = tester.binding.platformDispatcher;
    addTearDown(platform.clearLocaleTestValue);
    platform.localeTestValue = const Locale('ro', 'RO');
    await initLocale(Prefs());
    expect(locale.value, 'ro');
    expect(t('welcome'), 'Bun venit în Messenger');
    final time = DateTime(2025, 3, 5, 17, 7, 9).millisecondsSinceEpoch;
    expect(dayLabel(time), 'miercuri, 5 martie');
    expect(timeLabel(time), '17:07');
    expect(formatChatTime(time), '5 mar.');
    expect(localeDateTime(time), '05.03.2025, 17:07:09');
    await initLocale(Prefs(lang: 'en'));
    expect(t('welcome'), 'Welcome to Messenger');
    await initLocale(Prefs(lang: 'pl'));
    expect(locale.value, 'ro');
    platform.localeTestValue = const Locale('pl', 'PL');
    await initLocale(Prefs());
    expect(locale.value, 'en');
    await initLocale(Prefs(lang: 'ro'));
    expect(locale.value, 'ro');
  });
}
