import 'package:material_ui/material_ui.dart';
import 'package:ripplo/ui/theme.dart';
import 'package:ripplo/ui/design_tokens.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/routing/private_routes.dart';
import 'package:ripplo/ui/components/private_route_card.dart';

class _Window extends BriarWindow {
  _Window() : super('slot', () => true, () async => {}, (_) async {});
  int checks = 0;
  @override
  bool get canRelay {
    checks++;
    return false;
  }
}

class _Mobile extends Fake implements MobileFallback {
  final session = _Window();
  @override
  bool get privateTorRequired => true;
  @override
  bool get briarTor => true;
  @override
  String? privateRoutes(String id) => null;
  @override
  String privateIssues(String id) => '';
  @override
  Future<BriarWindow?> recoverBriar(String id) async => session;
}

void main() {
  testWidgets('Briar panel only refreshes on screen in foreground', (
    tester,
  ) async {
    final mobile = _Mobile();
    Widget panel(bool visible) => MaterialApp(
      theme: buildTheme(RipploColors.resolve(light: false)),
      home: Scaffold(
        body: SingleChildScrollView(
          child: TickerMode(
            enabled: visible,
            child: PrivateRouteCard(mobile, 'peer'),
          ),
        ),
      ),
    );
    await tester.pumpWidget(panel(true));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    final active = mobile.session.checks;
    expect(active, greaterThan(0));
    await tester.pumpWidget(panel(false));
    final hidden = mobile.session.checks;
    await tester.pump(const Duration(seconds: 3));
    expect(mobile.session.checks, hidden);
    await tester.pumpWidget(panel(true));
    await tester.pump(const Duration(seconds: 1));
    expect(mobile.session.checks, greaterThan(hidden));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    final paused = mobile.session.checks;
    await tester.pump(const Duration(seconds: 3));
    expect(mobile.session.checks, paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 1));
    expect(mobile.session.checks, greaterThan(paused));
    await tester.pumpWidget(const SizedBox());
  });
}
