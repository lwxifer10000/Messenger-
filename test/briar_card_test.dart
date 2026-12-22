import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/routing/private_routes.dart';
import 'package:ripplo/ui/components/private_route_card.dart';
import 'support/pump_screen.dart';

class _Routes extends Fake implements MobileFallback {
  _Routes(this.privateTorRequired, this.briarTor);
  @override
  final bool privateTorRequired;
  @override
  final bool briarTor;
  @override
  String? privateRoutes(String id) => null;
  @override
  String privateIssues(String id) => '';
  final restored = <String>[];
  @override
  Future<BriarWindow?> recoverBriar(String id) async {
    restored.add(id);
    return null;
  }
}

void main() {
  setUpAll(setUpGoldens);
  testWidgets('Briar panel follows policy and rebinds when contact changes', (
    tester,
  ) async {
    final tor = _Routes(true, true);
    Future<void> show(_Routes routes, String id) async {
      await pumpScreen(
        tester,
        PrivateRouteCard(routes, id),
        theme: Brightness.dark,
      );
      expect(find.textContaining('Nostr'), findsNothing);
      expect(find.textContaining('Session'), findsNothing);
    }

    await show(_Routes(false, false), 'a');
    expect(find.textContaining('Bramble LAN'), findsOneWidget);
    await show(_Routes(true, false), 'a');
    expect(find.textContaining('Bramble LAN'), findsNothing);
    await show(tor, 'a');
    expect(find.textContaining('Bramble Tor'), findsOneWidget);
    await show(tor, 'b');
    expect(tor.restored, ['a', 'b']);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
