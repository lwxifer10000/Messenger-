import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/widgets.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/message_receipt.dart';
import 'package:ripplo/ui/views/conversation_view.dart';

import 'support/fixtures.dart';
import 'support/pump_screen.dart';

void main() {
  setUpAll(setUpGoldens);
  test('relay acceptance is distinct from delivery and transfer progress', () {
    final s = RipploState();
    final m = Msg(s.map({'chatId': 'a', 'status': 'encrypting', 'total': 1}));
    expect(ReceiptState.forMessage(m), ReceiptState.pending);
    m.status = 'sending';
    m.progress = 1;
    expect(ReceiptState.forMessage(m), ReceiptState.pending);
    m.status = 'out_of_range';
    m['smpAt'] = {'a': 10};
    m['smpItems'] = {'a': 1};
    expect(ReceiptState.forMessage(m), ReceiptState.pending);
    m['smpItems'] = {'a': 0};
    expect(ReceiptState.forMessage(m), ReceiptState.sent);
    m.status = 'delivered';
    expect(ReceiptState.forMessage(m), ReceiptState.delivered);
    m['readByPeer'] = true;
    expect(ReceiptState.forMessage(m), ReceiptState.read);
    m.status = 'failed';
    m['attachmentMissing'] = true;
    expect(ReceiptState.forMessage(m), ReceiptState.failed);
  });

  test('partial group and unconfirmed SMS never get a pair of checks', () {
    final s = RipploState();
    final m = Msg(
      s.map({
        'chatId': 'g',
        'total': 2,
        'delivered': 1,
        'undelivered': ['b'],
        'status': 'out_of_range',
      }),
    );
    expect(ReceiptState.forMessage(m), ReceiptState.sent);
    m.status = 'delivered';
    expect(ReceiptState.forMessage(m), ReceiptState.sent);
    m.undelivered = [];
    m.delivered = 2;
    expect(ReceiptState.forMessage(m), ReceiptState.delivered);
    expect(ReceiptState.forSms('smsUnconfirmed'), ReceiptState.sent);
    expect(ReceiptState.forSms('smsSent'), ReceiptState.sent);
    expect(ReceiptState.forSms('smsDelivered'), ReceiptState.delivered);
    expect(ReceiptState.forSms('smsPending'), ReceiptState.pending);
    expect(ReceiptState.forSms('smsUndelivered'), ReceiptState.failed);
  });

  testWidgets('receipt uses Signal sizes and does not move the time', (
    tester,
  ) async {
    Future<void> show(ReceiptState state) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: MessageReceipt(
              state: state,
              color: const Color(0xff000000),
              sending: true,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 150));
    }

    await show(ReceiptState.pending);
    final receipt = find.byType(MessageReceipt);
    final paint = find.descendant(
      of: receipt,
      matching: find.byType(CustomPaint),
    );
    final slot = tester.getRect(receipt);
    expect(slot.size, const Size(20, 12));
    expect(tester.getSize(paint), const Size(12, 12));
    expect(find.byType(RotationTransition), findsOneWidget);
    await show(ReceiptState.sent);
    expect(tester.getSize(paint), const Size(12, 12));
    expect(tester.getRect(paint).right, slot.right);
    await show(ReceiptState.delivered);
    expect(tester.getSize(paint), const Size(18, 12));
    expect(tester.getRect(paint).right, slot.right);
    expect(tester.getRect(receipt), slot);
    await show(ReceiptState.read);
    expect(tester.getSize(paint), const Size(18, 12));
    expect(tester.getRect(receipt), slot);
  });

  testWidgets(
    'Romanian XFTP offers distinguish upload, download and delivery',
    (tester) async {
      final previous = locale.value;
      addTearDown(() => setLocale(previous));
      setLocale('ro');
      final sc = scene('chat-empty');
      final id = sc.id!;
      final s = sc.state;
      s.messages[id] = s.list<Msg>([
        for (final (i, status) in ['xftpSent', 'received', 'delivered'].indexed)
          {
            'id': 'doc-$i',
            'from': status == 'received' ? id : 'me',
            'chatId': id,
            'ts': sc.nowMs - (3 - i) * 20000,
            'status': status,
            'deliveryRoute': 'xftp',
            'total': 1,
            'delivered': status == 'delivered' ? 1 : 0,
            'att': {'kind': 'file', 'name': 'Arhivă-$i.zip', 'size': 27148415},
          },
      ]);
      await pumpScreen(
        tester,
        ChatView(id: id, state: s, live: false),
        theme: Brightness.dark,
        scene: sc,
      );
      expect(find.text(t('status_xftpSent')), findsOneWidget);
      expect(find.textContaining('XFTP · Descarcă'), findsOneWidget);
      expect(
        tester
            .widgetList<MessageReceipt>(find.byType(MessageReceipt))
            .map((r) => r.state),
        [ReceiptState.sent, ReceiptState.delivered],
      );
    },
  );

  testWidgets('only outgoing messages have accessible delivery symbols', (
    tester,
  ) async {
    final previous = locale.value;
    addTearDown(() => setLocale(previous));
    setLocale('ro');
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
      ('received', 'Ne vedem lângă lac?'),
      ('delivered', 'Da, pe la șase.'),
      ('received', 'Perfect! Îmi scrii când ajungi?'),
      ('delivered', 'Sigur. Am plecat acum.'),
      ('out_of_range', 'Sunt la debarcader.'),
      ('sending', 'Lângă barca albastră.'),
    ];
    s.messages[id] = s.list<Msg>([
      for (final (i, (status, text)) in rows.indexed)
        {
          'id': 'example-$i',
          'chatId': id,
          'from': status == 'received' ? id : 'me',
          'ts': sc.nowMs - (rows.length - i) * 120000,
          'status': status,
          'text': text,
          'total': 1,
          'delivered': status == 'delivered' ? 1 : 0,
          if (status == 'out_of_range') ...{
            'smpAt': {id: sc.nowMs - 119000},
            'smpItems': {id: 0},
            'undelivered': [id],
          },
        },
    ]);
    await pumpScreen(
      tester,
      ChatView(id: id, state: s, live: false, typingFreeze: Duration.zero),
      theme: Brightness.dark,
      scene: sc,
    );
    final receipts = tester.widgetList<MessageReceipt>(
      find.byType(MessageReceipt),
    );
    expect(receipts.map((r) => r.state), [
      ReceiptState.delivered,
      ReceiptState.delivered,
      ReceiptState.sent,
      ReceiptState.pending,
    ]);
    for (final item in find.byType(MessageReceipt).evaluate()) {
      expect(item.size, const Size(20, 12));
    }
    expect(receipts.last.label, t('status_sending'));
    expect(receipts.first.label, t('status_delivered'));
    expect(find.text(t('status_delivered')), findsNothing);
    await expectGolden(tester, 'messenger', 'bife69', Brightness.dark);
    await tester.tap(find.byType(MessageReceipt).first);
    await tester.pumpAndSettle();
    expect(find.text(t('status_delivered')), findsOneWidget);
  });
}
