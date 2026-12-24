import 'package:ripplo/ui/components/message_receipt.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/mesh/internet_routes.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/contact_internet.dart';
import 'package:ripplo/ui/views/conversation_view.dart';
import 'support/fixtures.dart';
import 'support/pump_screen.dart';

void main() {
  setUpAll(setUpGoldens);
  setUp(() => locale.value = 'ro');
  testWidgets('relay panel distinguishes a switch, offline and radio only', (
    tester,
  ) async {
    for (final (status, path, only, label) in [
      ('switching', InternetPath.mobile, false, 'net_switching'),
      ('online', InternetPath.wifi, false, 'mobileReady'),
      ('offline', InternetPath.none, false, 'net_offline'),
      ('offline', InternetPath.mobile, true, 'netRadioOnly'),
    ]) {
      await pumpScreen(
        tester,
        ContactInternet(
          smpEnabled: true,
          smpPaired: true,
          smpConnecting: status == 'switching',
          smpOffline: status == 'offline',
          path: path,
          radioOnly: only,
          onSmpChanged: (_) async {},
        ),
        theme: Brightness.dark,
      );
      expect(find.textContaining(t(label)), findsOneWidget);
      expect(
        find.textContaining('Rețea · '),
        only || path == InternetPath.none ? findsNothing : findsOneWidget,
      );
    }
  });
  testWidgets('individual messages retain the successful route', (
    tester,
  ) async {
    final sc = scene('chat-empty');
    final id = sc.id!;
    final s = sc.state;
    s.devCrypto = false;
    s.contact(id)!.verification = 'qr';
    s.chats.firstWhere((x) => x.id == id).name = 'Mara';
    s.neighbors.add(
      Neighbor(
        s.map({
          'node': 'test-peer',
          'medium': 'ble',
          'card': {'id': id},
        }),
      ),
    );
    final rows = [
      ('wifi', 'Am luat harta. Pornim?'),
      (null, 'Da, te aștept la pod.'),
      ('mobile', 'Am ieșit din cabană.'),
      ('radio', 'Sunt pe potecă, lângă izvor.'),
      (null, 'Te văd!'),
      ('bluetooth', 'Vin spre tine.'),
    ];
    s.messages[id] = s.list<Msg>([
      for (final (i, (route, text)) in rows.indexed)
        {
          'id': 'example-$i',
          'chatId': id,
          'from': route == null ? id : 'me',
          'ts': sc.nowMs - (rows.length - i) * 120000,
          'status': route == null ? 'received' : 'delivered',
          'delivered': 1,
          'total': 1,
          'deliveryRoute': route,
          'text': text,
        },
    ]);
    await pumpScreen(
      tester,
      ChatView(id: id, state: s, live: false, typingFreeze: Duration.zero),
      theme: Brightness.dark,
      scene: sc,
    );
    // The header omits the current transport. Per-message receipts below retain it.
    expect(find.text('Bluetooth'), findsNothing);
    expect(find.textContaining('Verificat'), findsNothing);
    expect(
      find.byTooltip("${t('identityConfirmed')}\n${t('method_qr')}"),
      findsOneWidget,
    );
    for (final path in ['Wi-Fi', 'date mobile', 'LoRa', 'Bluetooth']) {
      expect(find.text('Livrat prin $path'), findsNothing);
      expect(
        tester
            .widgetList<MessageReceipt>(find.byType(MessageReceipt))
            .map((r) => r.label),
        contains('Livrat prin $path'),
      );
    }
    await expectGolden(tester, 'messenger', 'handover', Brightness.dark);
  });
}
