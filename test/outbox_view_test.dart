import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/animated_symbol.dart';
import 'package:ripplo/ui/components/outbox_sheet.dart';
import 'package:ripplo/ui/views/chat_list_view.dart';
import 'support/pump_screen.dart';

void main() {
  setUpAll(setUpGoldens);
  late RipploState s;
  setUp(() {
    locale.value = 'ro';
    s = RipploState()
      ..chats = [
        {'id': 'a', 'name': 'Mara'},
        {'id': 'b', 'name': 'Grup de drumeție', 'type': 'group'},
      ];
    for (final (i, id, text) in [
      (0, 'a', 'Ne întâlnim la gară la ora 8.'),
      (1, 'b', 'geo:45.123,25.456'),
      (2, 'a', ''),
    ]) {
      final m = Msg(
        s.map({
          'from': 'me',
          'chatId': id,
          'id': 'item$i',
          'ts': i,
          'status': 'out_of_range',
          'total': i == 1 ? 5 : 1,
          'delivered': i == 1 ? 3 : 0,
          if (i == 1) 'retryPaused': true,
          if (i == 2) 'att': {'kind': 'image'},
          'text': text,
        }),
      );
      s.outbox[m.id] = m;
    }
  });

  testWidgets(
    'pending reactions use the picker animation but ordinary emoji stay text',
    (tester) async {
      s.outbox['item0']!
        ..text = '😂'
        ..['reaction'] = 1;
      s.outbox['item1']!.text = '😂';
      await pumpScreen(
        tester,
        OutboxSheet(state: s, time: (_) => '14:25'),
        theme: Brightness.dark,
      );
      final motion = tester.widget<EmojiMotion>(find.byType(EmojiMotion));
      expect(motion.picker, isTrue);
      expect(motion.symbol, '😂');
      expect(find.text('Reacție'), findsOneWidget);
      expect(find.text('😂'), findsOneWidget);
      locale.value = 'en';
      await tester.pumpAndSettle();
      expect(find.text('Reaction'), findsOneWidget);
    },
  );

  testWidgets('221 Tor wait is distinct from relay submission', (tester) async {
    final message = s.outbox['item0']!;
    message['smpAt'] = {'a': 1};
    await pumpScreen(tester, OutboxSheet(state: s, time: (_) => '14:25',
        waitingForTor: () => true), theme: Brightness.dark);
    expect(find.textContaining(t('torPending')), findsOneWidget);
    message['smpItems'] = {'a': 0};
    await tester.pumpAndSettle();
    expect(find.textContaining(t('torPending')), findsNothing);
    expect(find.textContaining(t('mobileSubmitted')), findsOneWidget);
  });

  testWidgets('220 outbox follows preview and membership restrictions', (tester) async {
    s.settings['hidePreviews'] = true;
    s.chats.last['excluded'] = true;
    await pumpScreen(tester, OutboxSheet(state: s, time: (_) => '14:25'),
        theme: Brightness.dark);
    expect(find.textContaining('gară'), findsNothing);
    expect(find.textContaining('drumeție'), findsNothing);
    expect(find.text('Mara'), findsWidgets);
  });

  testWidgets('pending removal has a label while a literal cross stays text', (
    tester,
  ) async {
    s.outbox['item0']!
      ..text = '✖️'
      ..['reaction'] = 2;
    s.outbox['item1']!.text = '✖️';
    await pumpScreen(
      tester,
      OutboxSheet(state: s, time: (_) => '14:25'),
      theme: Brightness.dark,
    );
    expect(find.text(t('reactionWithdrawn')), findsOneWidget);
    expect(find.text('✖️'), findsOneWidget);
  });

  testWidgets('outbox shortcut opens a private summary and links to chat', (
    tester,
  ) async {
    String? opened;
    await pumpScreen(
      tester,
      ChatsView(state: s, onOpenChat: (id) => opened = id),
      theme: Brightness.dark,
    );
    expect(find.text('Mesaje în așteptare'), findsOneWidget);
    expect(find.textContaining('gară'), findsNothing);
    await tester.tap(find.text('Mesaje în așteptare'));
    await tester.pumpAndSettle();
    expect(find.textContaining('45.123'), findsNothing);
    expect(find.textContaining('Livrat către 3 din 5'), findsOneWidget);
    await tester.tap(find.text('Grup de drumeție').last);
    await tester.pumpAndSettle();
    expect(opened, 'b');
    s.outbox.clear();
    s.touch();
    await tester.pumpAndSettle();
    expect(find.text('Mesaje în așteptare'), findsNothing);
  });

  testWidgets('a missing file is distinct from a network failure', (
    tester,
  ) async {
    s.outbox['item2']!['attachmentMissing'] = true;
    await pumpScreen(
      tester,
      OutboxSheet(state: s, time: (_) => '14:25'),
      theme: Brightness.dark,
    );
    expect(find.text('Atașament indisponibil'), findsOneWidget);
    expect(find.text(t('retry')), findsNWidgets(3));
  });

  testWidgets('pause, resume and retry update the open sheet', (tester) async {
    await pumpScreen(
      tester,
      OutboxSheet(
        state: s,
        time: (i) => ['14:25', '14:27', '14:32'][i],
        onPause: (id, value) async {
          s.outbox[id]!['retryPaused'] = value;
        },
        onRetry: (id) async {
          s.outbox.remove(id);
          s.touch();
        },
      ),
      theme: Brightness.dark,
    );
    await tester.pumpAndSettle();
    await expectGolden(tester, 'messenger', 'outbox', Brightness.dark);
    await tester.tap(find.text('Reia'));
    await tester.pumpAndSettle();
    expect(find.text('Pauză'), findsNWidgets(3));
    await tester.tap(find.text('Pauză').first);
    await tester.pumpAndSettle();
    expect(s.outbox['item0']!.retryPaused, isTrue);
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.text('Reîncearcă').first);
      await tester.pumpAndSettle();
    }
    expect(find.text(t('outEmpty')), findsOneWidget);
  });
}
