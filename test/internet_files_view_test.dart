import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/core/direct_document.dart';
import 'package:ripplo/simplex/rtc.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/chat_document.dart';
import 'support/pump_screen.dart';

void main() {
  setUpAll(setUpGoldens);
  for (final theme in Brightness.values) {
    testWidgets('file privacy and progress on 320dp ${theme.name}', (
      tester,
    ) async {
      locale.value = 'ro';
      final relay = theme == Brightness.dark;
      final options = relay
          ? RtcOptions.turn('turn.example.org:5349', 'user', 'secret')
          : RtcOptions.turn('turns:relay.example.org:443', 'user', 'test');
      final docs = DirectDocuments(
        (peer, n) => null,
        (_, _, _) async {},
        (_) {},
        options: (_) => options,
      );
      expect(
        docs.stage(
          'peer',
          'clip lung 2026 1234567891234567891234567890.mp4',
          2000000000,
          'token',
        ),
        isTrue,
      );
      await pumpScreen(
        tester,
        Center(child: SizedBox(width: 320, child: DirectFileBar(docs, 'peer'))),
        theme: theme,
      );
      expect(find.text(t('streamTurn')), relay ? findsOneWidget : findsNothing);
      expect(find.text(t('streamDirect')), findsNothing);
      expect(find.textContaining('Internet'), findsOneWidget);
      expect(find.textContaining('secret'), findsNothing);
      expect(tester.takeException(), isNull);
      docs.current!
        ..started = true
        ..record(990000000, elapsedMs: 1000)
        ..record(1000000000, elapsedMs: 2000);
      await tester.pumpWidget(const SizedBox.shrink());
      await pumpScreen(
        tester,
        Center(child: SizedBox(width: 320, child: DirectFileBar(docs, 'peer'))),
        theme: theme,
      );
      expect(find.textContaining('50%'), findsOneWidget);
      expect(find.textContaining('MiB/s'), findsOneWidget);
      expect(tester.takeException(), isNull);
      docs.current!.setRecovery(true);
      await tester.pumpWidget(const SizedBox.shrink());
      await pumpScreen(
        tester,
        Center(child: SizedBox(width: 320, child: DirectFileBar(docs, 'peer'))),
        theme: theme,
      );
      expect(find.text(t('streamRecovery')), findsOneWidget);
      expect(find.textContaining('50%'), findsOneWidget);
      expect(find.textContaining('MiB/s'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
