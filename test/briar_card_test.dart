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
  final pendingIds = <String>{};
  @override
  bool pendingReserve(String id) => pendingIds.contains(id);
  final restored = <String>[];
  final keys = <String>[];
  @override
  Future<String> nostrPublicKey(String id) async {
    keys.add(id);
    return 'a' * 64;
  }

  @override
  Future<BriarWindow?> recoverBriar(String id) async {
    restored.add(id);
    return null;
  }
}

void main() {
  setUpAll(setUpGoldens);
  testWidgets(
    'Nostr key is requested only after expansion and stays scoped to contact',
    (tester) async {
      final routes = _Routes(false, false);
      Future<void> show(String id) => pumpScreen(
        tester,
        SingleChildScrollView(child: PrivateRouteCard(routes, id)),
        theme: Brightness.light,
      );
      await show('a');
      expect(routes.keys, isEmpty);
      await tester.tap(find.textContaining('Nostr'));
      await tester.pumpAndSettle();
      expect(routes.keys, ['a']);
      expect(find.textContaining('a' * 64), findsOneWidget);
      await show('b');
      expect(routes.keys, ['a']);
      expect(find.textContaining('a' * 64), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'A pending Nostr route shows the disconnect control and receive warning',
    (tester) async {
      final routes = _Routes(false, false)..pendingIds.add('a');
      await pumpScreen(
        tester,
        SingleChildScrollView(child: PrivateRouteCard(routes, 'a')),
        theme: Brightness.light,
      );
      await tester.tap(find.textContaining('Nostr'));
      await tester.pumpAndSettle();
      expect(find.text('Disconnect Nostr'), findsOneWidget);
      expect(find.text('Receive check failed'), findsOneWidget);
      expect(find.text('Enable route'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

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
      expect(
        find.textContaining('Nostr'),
        routes.privateTorRequired ? findsNothing : findsOneWidget,
      );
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
