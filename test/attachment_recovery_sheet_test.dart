import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/core/messenger_core.dart' show Core;
import 'package:ripplo/crypto/database_vault.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart' show MeshBridge;
import 'package:ripplo/translations.dart' show t;
import 'package:ripplo/ui/components/attachment_recovery_sheet.dart';
import 'package:ripplo/util/byte_encoding.dart' show b64, utf8;

import 'support/pump_screen.dart';

class _Device extends Fake implements MeshBridge {
  int checks = 0;
  bool protected = false;
  final payloads = <String, String>{};

  @override
  Future<void> secureRecovery(bool on) async {
    protected = on;
  }

  @override
  Future<HistoryRow> inspectArchive(String code, {HistoryRow? attachment}) async {
    expect(protected, isTrue);
    expect(code, '12345' * 6);
    expect(attachment?['identity'], 'current');
    expect(attachment?['files'], hasLength(2));
    checks++;
    return {'verified': true, 'sealedBlobs': payloads};
  }
}

class _Core extends Fake implements Core {
  _Core(this.dbOrNull);
  @override
  Db? dbOrNull;
  @override
  Db get db => dbOrNull!;
  @override
  final state = RipploState()
    ..ready = true
    ..profile = {'ripploId': 'current'}
    ..chats = [{'id': 'peer', 'name': 'Alice'}];
  @override
  final _Device mesh = _Device();
  @override
  Set<String> unsent = {};
  @override
  Chat? chatOf(String id) => state.chats.where((c) => c.id == id).firstOrNull;
  @override
  bool localCopyIdle(String id, String blob) => true;
}

void main() {
  setUpAll(setUpGoldens);
  testWidgets('231 one protected review per selection, lock and cancel clear it before confirmation',
      (tester) async {
    const files = <LocalAttachment>[
      (id: 'first', blob: 'firstBlob', peer: 'peer', size: 3),
      (id: 'last', blob: 'lastBlob', peer: 'peer', size: 3),
    ];
    final vault = Vault(List.filled(32, 3));
    final core = _Core(Db(MemoryRawStore(), vault));
    addTearDown(core.db.close);
    addTearDown(core.state.dispose);
    final bytes = Uint8List.fromList([7, 8, 9]);
    for (final file in files) {
      await core.db.putMsg({
        'id': file.id, 'chatId': file.peer, 'from': file.peer, 'ts': 41,
        'status': 'received', 'attachmentMissing': true,
        'att': {'kind': 'file', 'attId': file.blob, 'size': 3,
          'name': 'private/folder/${file.id}\u202e.pdf'},
      });
      core.mesh.payloads[file.id] = b64(await vault.seal(bytes, utf8('blobs/${file.blob}')));
    }
    int? restored;
    await pumpScreen(tester, Builder(builder: (context) => GestureDetector(
      onTap: () async {
        restored = await showGeneralDialog<int>(
          context: context,
          pageBuilder: (context, _, _) => AttachmentRecoverySheet(core, files, core.mesh),
        );
      },
      child: const Text('Open recovery'),
    )), theme: Brightness.dark);

    Future<void> tap(String label) async {
      final action = find.text(label);
      await tester.ensureVisible(action);
      await tester.tap(action);
      for (var n = 0; n < 12; n++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    Future<void> review() async {
      await tester.enterText(find.byType(EditableText), '12345' * 6);
      await tester.pump();
      await tap(t('backupFind229'));
      expect(find.byType(EditableText), findsNothing);
      expect(find.text(t('backupConfirm231')), findsOneWidget);
      for (final file in files) {
        expect(await core.db.has('blobs', file.blob), isFalse);
      }
    }

    await tap('Open recovery');
    await review();
    expect(core.mesh.checks, 1);
    expect(find.textContaining('first.pdf'), findsOneWidget);
    expect(find.textContaining('last.pdf'), findsOneWidget);
    expect(find.textContaining('private/folder'), findsNothing);
    core.state.lockedCall = true;
    await tester.pumpAndSettle();
    expect(find.text(t('backupConfirm231')), findsNothing);
    expect(find.textContaining('Alice'), findsNothing);
    expect(find.textContaining('first.pdf'), findsNothing);
    expect(find.textContaining('last.pdf'), findsNothing);
    core.state.lockedCall = false;
    await tester.pumpAndSettle();
    expect(find.text(t('backupConfirm231')), findsNothing);
    final unavailable = core.mesh.payloads.remove('last')!;
    await review();
    expect(find.textContaining('first.pdf'), findsOneWidget);
    expect(find.textContaining('last.pdf'), findsNothing);
    await tap(t('cancel'));
    core.mesh.payloads['last'] = unavailable;
    expect(core.mesh.protected, isFalse);
    expect(restored, isNull);
    await tap('Open recovery');
    await review();
    expect(core.mesh.checks, 3);
    await core.db.putMsg({'id': 'new', 'chatId': 'unrelated', 'from': 'unrelated',
      'ts': 60, 'status': 'received', 'text': 'Still reviewing'});
    await tester.pump();
    expect(find.textContaining('first.pdf'), findsOneWidget);
    expect(find.textContaining('last.pdf'), findsOneWidget);
    await tap(t('backupConfirm231'));
    expect(restored, 2);
    expect(core.mesh.protected, isFalse);
    for (final file in files) {
      expect(await core.db.getBin('blobs', file.blob), bytes);
    }
  });
}
