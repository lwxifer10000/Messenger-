import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/ui/components/animated_symbol.dart';
import 'package:ripplo/ui/components/chat_tools.dart';

void main() {
  testWidgets('emoji motion comes to rest and replays on tap', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Center(child: AnimatedSymbol('😂'))),
    );
    expect(tester.getSize(find.byType(EmojiMotion)), const Size.square(52));
    await tester.pump(const Duration(milliseconds: 350));
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pump(const Duration(milliseconds: 4600));
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pumpAndSettle();
    expect(tester.hasRunningAnimations, isFalse);
    await tester.tap(find.byType(EmojiMotion));
    await tester.pump();
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
  testWidgets('compact faces animate then respect reduced motion', (
    tester,
  ) async {
    Widget row(bool reduce) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduce),
        child: Row(
          children: [
            for (final s in ['😎', '😡', '😱', '😇', '🥹', '🎉', '👋', '❤️'])
              EmojiMotion(s),
          ],
        ),
      ),
    );
    await tester.pumpWidget(row(false));
    await tester.pump(const Duration(milliseconds: 230));
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pumpWidget(row(true));
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
    expect(tester.takeException(), isNull);
  });
  test('each category has 24 distinct single emoji', () {
    expect(emojiSets, hasLength(9));
    for (final group in emojiSets) {
      expect(group, hasLength(24));
      for (final symbol in group) {
        expect(symbol.characters.length, 1, reason: symbol);
        expect(isChatEmoji(symbol), isTrue);
      }
    }
  });
  testWidgets('all picker symbols respect reduced motion', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Wrap(
            children: [
              for (final s in emojiSets.expand((list) => list))
                EmojiMotion(s, picker: true),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(emojiSets.expand((list) => list).toSet().length, 216);
    expect(find.byType(EmojiMotion), findsNWidgets(216));
    expect(tester.hasRunningAnimations, isFalse);
    expect(tester.takeException(), isNull);
  });
}
