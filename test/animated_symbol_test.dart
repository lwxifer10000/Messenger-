import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/ui/components/animated_symbol.dart';
import 'package:ripplo/ui/components/chat_tools.dart';

void main() {
  testWidgets('emoji motion comes to rest and replays on tap', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Center(child: AnimatedSymbol('😂'))),
    );
    await tester.pump(const Duration(milliseconds: 350));
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pumpAndSettle();
    expect(tester.hasRunningAnimations, isFalse);
    await tester.tap(find.byType(EmojiMotion));
    await tester.pump();
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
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
    expect(emojiSets.expand((list) => list).toSet().length, 144);
    expect(find.byType(EmojiMotion), findsNWidgets(144));
    expect(tester.hasRunningAnimations, isFalse);
    expect(tester.takeException(), isNull);
  });
}
