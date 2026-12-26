import 'dart:convert';
import 'dart:typed_data';
import 'package:image/image.dart' as img;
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
  final guest = BriarWindow('other', () => true, () async => {}, (_) async {})
    ..authorScope = 'a' * 64
    ..author = 'b' * 64
    ..automatic = true;
  @override
  Map<BriarWindow, String> briarInvitees(BriarWindow current) => {
    guest: 'Alice',
  };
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
  testWidgets('Briar renders a received JPEG above the local sending limit', (
    tester,
  ) async {
    final mobile = _Mobile();
    final jpg = img.encodeJpg(img.Image(width: 4, height: 4));
    // Insert a valid JPEG comment immediately after the start marker.
    final length = 32740 - jpg.length - 2;
    final photo = Uint8List.fromList([
      ...jpg.take(2),
      255,
      254,
      length >> 8,
      length & 255,
      ...List.filled(length - 2, 65),
      ...jpg.skip(2),
    ]);
    mobile.session
      ..author = 'c' * 64
      ..entries.add({
        'text': 'photo',
        'out': false,
        'parts': [
          {'type': 'image/jpeg', 'data': base64Encode(photo)},
        ],
      });
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(RipploColors.resolve(light: false)),
        home: Scaffold(
          body: SingleChildScrollView(child: PrivateRouteCard(mobile, 'peer')),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(
      find.byWidgetPredicate(
        (w) =>
            w is Image &&
            w.image is MemoryImage &&
            (w.image as MemoryImage).bytes.length == 32740,
      ),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Briar explains how to restart interrupted pairing', (
    tester,
  ) async {
    final mobile = _Mobile();
    mobile.session.issue = 'handover';
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(RipploColors.resolve(light: false)),
        home: Scaffold(
          body: SingleChildScrollView(child: PrivateRouteCard(mobile, 'peer')),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(
      find.textContaining(RegExp('linkuri noi|new links')),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Briar selector queues a single group for two paired contacts', (
    tester,
  ) async {
    final mobile = _Mobile();
    mobile.session
      ..automatic = true
      ..authorScope = 'a' * 64
      ..author = 'c' * 64;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(RipploColors.resolve(light: false)),
        home: Scaffold(
          body: SingleChildScrollView(
            child: SizedBox(
              width: 330,
              child: PrivateRouteCard(mobile, 'peer'),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final guest = find.textContaining('Alice · bbbbbbbb');
    await tester.ensureVisible(guest);
    await tester.tap(guest);
    await tester.pump();
    await tester.enterText(find.byType(TextField).first, 'Project');
    await tester.enterText(find.byType(TextField).at(1), 'Bun venit');
    final create = find.textContaining(RegExp('Invit.*2 contact'));
    await tester.ensureVisible(create);
    await tester.tap(create);
    await tester.pump();
    expect(mobile.session.entries.single['text'], 'Project');
    expect(mobile.guest.entries.single['note'], 'Bun venit');
    expect(
      mobile.guest.entries.single['salt'],
      mobile.session.entries.single['salt'],
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });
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
