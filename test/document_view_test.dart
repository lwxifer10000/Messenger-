import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show Text;
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/core/direct_document.dart';
import 'package:ripplo/simplex/rtc.dart';
import 'package:ripplo/util/byte_encoding.dart' show b64;
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/chat_document.dart';
import 'package:ripplo/ui/components/location_sheet.dart';
import 'package:ripplo/ui/views/conversation_view.dart';
import 'support/fixtures.dart';
import 'support/pump_screen.dart';

void main() {
  // A transfer is cancelled if the user replaces the active settings object.
  final relayProfile = RtcOptions.turn('turns:relay.example.org:443', 'user', 'test');
  setUpAll(setUpGoldens);
  setUp(() => locale.value = 'ro');
  testWidgets('Guard does not export after cancellation or a vault lock', (
    tester,
  ) async {
    final methods = <String>[];
    final bridge = tester.binding.defaultBinaryMessenger;
    bridge.setMockMethodCallHandler(documentChannel, (call) async {
      methods.add(call.method);
      return true;
    });
    addTearDown(() => bridge.setMockMethodCallHandler(documentChannel, null));
    await pumpScreen(tester, const Text('file'), theme: Brightness.dark);
    final context = tester.element(find.text('file'));
    var unlocked = true;
    for (final action in ['cancel', 'lock', 'save']) {
      final result = ChatDocuments.saveBytes(
        context,
        'archive.zip',
        Uint8List(20),
        current: () => unlocked,
      );
      await tester.pumpAndSettle();
      expect(find.text(t('guardIncomplete')), findsOneWidget);
      expect(methods, isEmpty);
      unlocked = action != 'lock';
      await tester.tap(
        find.text(t(action == 'cancel' ? 'cancel' : 'continue')),
      );
      await tester.pumpAndSettle();
      expect(await result, action == 'save');
      unlocked = true;
    }
    expect(methods, ['save']);
  });
  for (final large in [false, true]) {
    testWidgets(
      'photo auto-open requires a visible chat and bounded size large=$large',
      (tester) async {
        final docs = DirectDocuments(
          (peer, n) => null,
          (_, _, _) async {},
          (_) {},
          options: (_) => relayProfile,
          storePhoto: (_, _, _) async => true,
          post: (_, _) async {},
        );
        final commands = <String>[];
        final bridge = tester.binding.defaultBinaryMessenger;
        bridge.setMockMethodCallHandler(documentChannel, (call) async {
          commands.add(call.method);
          return false;
        });
        addTearDown(() {
          docs.cancel(remote: true);
          bridge.setMockMethodCallHandler(documentChannel, null);
        });
        docs.receiveInternet('a', {
          't': 'rtcFile',
          'k': 'invite',
          'v': 1,
          'photo': true,
          'id': 'ab' * 16,
          'name': 'poza.jpg',
          'size': inlineFileMax + (large ? 1 : 0),
          'key': b64(Uint8List(32)),
          'ts': DateTime.now().millisecondsSinceEpoch,
        });
        var open = false;
        await pumpScreen(
          tester,
          DirectFileBar(docs, 'a', canAutoReceive: () => open),
          theme: Brightness.dark,
        );
        expect(commands, isEmpty);
        expect(find.textContaining(t('photoOpenChat')), findsOneWidget);
        open = true;
        await pumpScreen(
          tester,
          DirectFileBar(docs, 'a', canAutoReceive: () => open),
          theme: Brightness.dark,
        );
        await tester.pumpAndSettle();
        if (large) {
          expect(commands, isEmpty);
          expect(find.text(t('photoLargeChat')), findsOneWidget);
          await tester.tap(find.bySemanticsLabel(t('photoOpenChat')).first);
          await tester.pumpAndSettle();
        }
        expect(commands, ['receivePhoto']);
      },
    );
  }

  testWidgets('picker preserves binary data and handles cancellation', (
    tester,
  ) async {
    final bytes = Uint8List.fromList([0, 255, 1, 7]);
    final bridge = tester.binding.defaultBinaryMessenger;
    bridge.setMockMethodCallHandler(ChatDocuments.channel, (call) async {
      expect(call.method, 'pick');
      return {'name': '../plan.bin', 'bytes': bytes};
    });
    final result = await ChatDocuments.pick();
    expect(result!.name, 'plan.bin');
    expect(result.bytes, bytes);
    bridge.setMockMethodCallHandler(ChatDocuments.channel, (_) async => null);
    expect(await ChatDocuments.pick(), isNull);
    expect(fileSizeLabel(20 * 1024 * 1024), '20,0 MiB');
  });

  testWidgets('file picker is hidden for radio routes', (tester) async {
    int taps = 0;
    for (final warning in [null, 'LoRa']) {
      await pumpScreen(
        tester,
        AttachmentSheet(
          recipient: 'Ana',
          dismiss: () {},
          pickMedia: () {},
          pickDocument: () {
            taps++;
          },
          radioWarning: warning,
          sendPoint: (_) {},
        ),
        theme: Brightness.light,
      );
      final pick = find.text(t('documentPick'));
      if (warning == null) {
        await tester.tap(pick);
        expect(taps, 1);
      } else {
        expect(pick, findsNothing);
      }
    }
  });

  testWidgets('a full progress bar still waits for the storage receipt', (
    tester,
  ) async {
    final sc = scene('chat-empty');
    final id = sc.id!;
    final s = sc.state;
    s.messages[id] = s.list<Msg>([
      {
        'id': 'waiting',
        'chatId': id,
        'from': 'me',
        'ts': sc.nowMs,
        'status': 'sending',
        'progress': 1.0,
        'att': {'name': 'Hartă.pdf', 'kind': 'file', 'size': 130000},
      },
    ]);
    await pumpScreen(
      tester,
      ChatView(id: id, state: s, live: false, typingFreeze: Duration.zero),
      theme: Brightness.dark,
      scene: sc,
    );
    expect(find.text('Se verifică salvarea'), findsOneWidget);
    expect(find.text('100%'), findsNothing);
    s.msgs(id)!.single.status = 'delivered';
    await tester.pumpAndSettle();
    expect(find.text('Se verifică salvarea'), findsNothing);
  });

  testWidgets('save a copy only after tapping a document', (tester) async {
    final sc = scene('chat-empty');
    final id = sc.id!;
    final s = sc.state;
    // Model the Android bridge and a contact verified by QR.
    s.devCrypto = false;
    s.contact(id)!.verification = 'qr';
    s.chats.firstWhere((x) => x.id == id).name = 'Mara';
    final bytes = Uint8List(45216);
    s.messages[id] = s.list<Msg>([
      {
        'id': 'first',
        'chatId': id,
        'from': id,
        'ts': sc.nowMs - 300000,
        'status': 'received',
        'text': 'Am pus aici traseul pentru mâine.',
        'att': {
          'name': 'Traseu spre cabană.gpx',
          'kind': 'file',
          'size': bytes.length,
          'bytes': bytes,
        },
      },
      {
        'id': 'second',
        'chatId': id,
        'from': 'me',
        'ts': sc.nowMs - 120000,
        'status': 'delivered',
        'delivered': 1,
        'total': 1,
        'reusedChunks': 4,
        'att': {'name': 'Hartă Bucegi.pdf', 'kind': 'file', 'size': 2516582},
        'text': 'Și harta pentru drum.',
      },
    ]);
    final exported = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      ChatDocuments.channel,
      (call) async {
        exported.add(call);
        return false;
      },
    );
    await pumpScreen(
      tester,
      ChatView(id: id, state: s, live: false, typingFreeze: Duration.zero),
      theme: Brightness.dark,
      scene: sc,
    );
    expect(find.textContaining('Salvează o copie'), findsNWidgets(2));
    expect(find.text('Transfer reluat · 4 fragmente păstrate'), findsOneWidget);
    expect(exported, isEmpty);
    await expectGolden(tester, 'messenger', 'documents', Brightness.dark);
    await tester.tap(find.text('Traseu spre cabană.gpx'));
    await tester.pump();
    expect(exported.single.method, 'save');
    expect(
      (exported.single.arguments as Map)['name'],
      'Traseu spre cabană.gpx',
    );
    expect((exported.single.arguments as Map)['bytes'], bytes);
  });

  for (final theme in Brightness.values) {
    testWidgets('video document actions ${theme.name}', (tester) async {
      final sc = scene('chat-empty');
      final id = sc.id!;
      final s = sc.state;
      s.devCrypto = false;
      s.neighbors = [
        {
          'card': {'id': id},
          'medium': 'l2cap',
        },
      ];
      s.contact(id)!.verification = 'qr';
      s.chats.firstWhere((x) => x.id == id).name = 'Mara';
      s.messages[id] = s.list<Msg>([
        {
          'id': 'trail',
          'chatId': id,
          'from': id,
          'ts': sc.nowMs - 300000,
          'status': 'received',
          'text': 'Uite cum se vede cascada de pe pod.',
          'att': {
            'name': 'Cascada.mp4',
            'kind': 'file',
            'attId': 'a',
            'size': 8765432,
          },
        },
        {
          'id': 'return',
          'chatId': id,
          'from': 'me',
          'ts': sc.nowMs - 120000,
          'status': 'delivered',
          'delivered': 1,
          'total': 1,
          'text': 'Eu am filmat de pe potecă.',
          'att': {
            'name': 'Spre cabană.mov',
            'kind': 'file',
            'attId': 'b',
            'size': 5123456,
          },
        },
      ]);
      await pumpScreen(
        tester,
        ChatView(id: id, state: s, live: false),
        theme: theme,
        scene: sc,
      );
      expect(find.textContaining('· Redă'), findsNWidgets(2));
      await expectGolden(tester, 'messenger', 'video-documents', theme);
      tester.view.physicalSize = const Size(640, 1280);
      tester.platformDispatcher.textScaleFactorTestValue = 1.4;
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  }
}
