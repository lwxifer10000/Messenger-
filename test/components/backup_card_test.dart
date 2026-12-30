import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/ui/components/backup_card.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart' as bridge;
import 'package:ripplo/ui/theme.dart';
import 'package:ripplo/ui/design_tokens.dart';
import 'package:ripplo/ui/ui_request_state.dart';

class NativeMesh implements bridge.Mesh, bridge.RecoveryPrivacy {
  final secure = <bool>[];
  String? copied;
  bool failWindow = false;
  @override
  Future<void> secureRecovery(bool on) async {
    if (on && failWindow) {
      throw const bridge.MeshError('window_protection', 'window_protection');
    }
    secure.add(on);
  }

  @override
  Future<void> copyRecovery(String code) async {
    copied = code;
  }

  Map<String, Object?> status = {'enabled': false, 'lastAt': 0, 'folder': null};
  int created = 0;
  bool allowed = true;
  Completer<String>? pending;
  int attempts = 0;
  bool truncated = false;
  @override
  Future<({bool biometric, bool deviceCredential})> authAvailable() async =>
      (biometric: false, deviceCredential: allowed);

  @override
  bool get isNative => true;

  Completer<Map<String, Object?>>? nextStatus;
  @override
  Future<Map<String, Object?>> backupStatus() async {
    final pending = nextStatus;
    nextStatus = null;
    return pending == null ? status : await pending.future;
  }

  @override
  Future<String> backupShowCode() async {
    expect(secure.last, isTrue);
    return '111112222233333444446666655555';
  }

  @override
  Future<String> backupEnable() async {
    attempts++;
    if (pending != null) return pending!.future;
    status = {'enabled': true, 'lastAt': 0, 'folder': null};
    expect(secure.last, isTrue);
    return '111112222233333444446666655555';
  }

  @override
  Future<String> backupChooseFolder() async {
    status['folder'] = 'Docs';
    return 'Docs';
  }

  @override
  Future<bool> authenticate(String reason) async => true;

  @override
  Future<Map<String, Object?>> backupCreate(
    String mode,
    Map<String, Object?> meta,
  ) async {
    created++;
    if (truncated) return {'ok': false, 'size': 0};
    status['lastAt'] = 1700000000000;
    return {'ok': true, 'size': 2000, 'name': 'test.rbk'};
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _InspectionMesh extends NativeMesh implements bridge.MeshBridge {
  int checks = 0;
  @override
  bridge.Unsub on(String event, void Function(Map<String, Object?> data) cb) => () {};

  @override
  Future<Map<String, Object?>> inspectArchive(String code,
      {Map<String, Object?>? attachment}) async {
    expect(secure.last, isTrue);
    expect(code, '12345' * 6);
    expect(attachment, isNull);
    checks++;
    return {
      'verified': true, 'chats': 3, 'messages': 900, 'attachments': 42,
      'missing': 2, 'removed': 1, 'external': 9, 'orphaned': 0,
    };
  }
}

void main() {
  Future<void> pumpCard(WidgetTester tester, NativeMesh mesh) async {
    final colors = RipploColors.resolve(
      light: false,
      accent: hexColor('#4f9cf9'),
      gradient: null,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(colors),
        home: Material(
          child: SingleChildScrollView(child: BackupCard(mesh: mesh)),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('229 archive report discloses missing files without replacing data', (tester) async {
    final mesh = _InspectionMesh();
    await pumpCard(tester, mesh);
    final check = find.text(t('checkBackup212')).last;
    await tester.ensureVisible(check);
    await tester.tap(check);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), '12345' * 6);
    await tester.pumpAndSettle();
    await tester.ensureVisible(check);
    await tester.tap(check);
    await tester.pumpAndSettle();
    expect(mesh.checks, 1);
    expect(mesh.created, 0);
    expect(find.text(t('backupPartial229')), findsOneWidget);
    expect(find.textContaining('900'), findsOneWidget);
    expect(find.text(t('backupExternal229')), findsOneWidget);
    expect(find.byType(EditableText), findsNothing);
    await tester.tap(find.text(t('done')));
    await tester.pumpAndSettle();
    expect(mesh.secure.last, isFalse);
  });

  testWidgets('window protection failure prevents enrolment and allows retry', (
    tester,
  ) async {
    final mesh = NativeMesh()..failWindow = true;
    await pumpCard(tester, mesh);
    await tester.tap(find.text(t('backupEnable')));
    await tester.pumpAndSettle();
    expect(mesh.attempts, 0);
    expect(find.text(t('bk_window_protection')), findsOneWidget);
    mesh.failWindow = false;
    await tester.tap(find.text(t('backupEnable')));
    await tester.pumpAndSettle();
    expect(mesh.attempts, 1);
    expect(find.textContaining('11111 22222'), findsOneWidget);
    ui.reset();
  });

  testWidgets('stale status failure cannot overwrite successful setup', (
    tester,
  ) async {
    final stale = Completer<Map<String, Object?>>();
    final mesh = NativeMesh()..nextStatus = stale;
    await pumpCard(tester, mesh);
    await tester.tap(find.text(t('backupEnable')));
    await tester.pumpAndSettle();
    expect(find.textContaining('11111 22222'), findsOneWidget);
    stale.completeError(const bridge.MeshError('storage', 'storage'));
    await tester.pumpAndSettle();
    expect(find.text(t('bk_storage')), findsNothing);
  });

  testWidgets('a stalled post-export status does not lock the controls', (
    tester,
  ) async {
    final mesh = NativeMesh();
    mesh.status['enabled'] = true;
    await pumpCard(tester, mesh);
    mesh.nextStatus = Completer<Map<String, Object?>>();
    await tester.tap(find.text(t('backupNow')));
    await tester.pump();
    expect(mesh.created, 1);
    await tester.pump(const Duration(seconds: 11));
    await tester.pumpAndSettle();
    expect(find.text(t('backupStatusTimeout')), findsOneWidget);
    await tester.tap(find.text(t('backupNow')));
    await tester.pumpAndSettle();
    expect(mesh.created, 2);
    expect(find.text(t('backupStatusTimeout')), findsNothing);
    ui.reset();
  });

  testWidgets(
    'recovery digits are hidden when Messenger goes into the background',
    (tester) async {
      final mesh = NativeMesh();
      await pumpCard(tester, mesh);
      await tester.tap(find.text(t('backupEnable')));
      await tester.pumpAndSettle();
      expect(find.textContaining('11111 22222'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.textContaining('11111 22222'), findsNothing);
      expect(find.text(t('showCode')), findsOneWidget);
      expect(mesh.secure, [true, false]);
      ui.reset();
    },
  );

  testWidgets('display does not submit secrets to autofill automatically', (
    tester,
  ) async {
    final mesh = NativeMesh();
    await pumpCard(tester, mesh);
    await tester.tap(find.text(t('backupEnable')));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(AutofillGroup), findsNothing);
    expect(find.byType(SelectableText), findsNothing);
  });

  testWidgets(
    'activation gives immediate feedback and allows retry after auth failure',
    (tester) async {
      final mesh = NativeMesh()..pending = Completer<String>();
      await pumpCard(tester, mesh);
      await tester.tap(find.text(t('backupEnable')));
      await tester.pump();
      expect(find.text(t('backupPreparing')), findsOneWidget);
      expect(mesh.attempts, 1);
      mesh.pending!.completeError(
        const bridge.MeshError('auth_failed', 'auth_failed'),
      );
      await tester.pumpAndSettle();
      expect(find.text(t('bk_auth_failed')), findsOneWidget);
      mesh.pending = null;
      await tester.tap(find.text(t('backupEnable')));
      await tester.pumpAndSettle();
      expect(find.textContaining('11111 22222'), findsOneWidget);
      expect(mesh.attempts, 2);
      ui.reset();
    },
  );

  testWidgets('interrupted setup reuses the enrolled secret on retry', (
    tester,
  ) async {
    final mesh = NativeMesh();
    await pumpCard(tester, mesh);
    mesh.status['enabled'] = true;
    await tester.tap(find.text(t('backupEnable')));
    await tester.pumpAndSettle();
    expect(mesh.attempts, 0);
    expect(find.textContaining('11111 22222'), findsOneWidget);
    expect(find.text(t('codeWritten')), findsOneWidget);
  });

  testWidgets('without a screen lock no recovery secret is created', (
    tester,
  ) async {
    final mesh = NativeMesh()..allowed = false;
    await pumpCard(tester, mesh);
    await tester.tap(find.text(t('backupEnable')));
    await tester.pumpAndSettle();
    expect(mesh.status['enabled'], false);
    expect(mesh.secure, isEmpty);
    expect(ui.toastText, t('screenLockRequired'));
    ui.reset();
  });

  testWidgets(
    'password manager needs an explicit action and is cleared on close',
    (tester) async {
      final mesh = NativeMesh();
      await pumpCard(tester, mesh);
      await tester.tap(find.text(t('backupEnable')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(t('saveRecovery')));
      await tester.pump();
      expect(find.byType(AutofillGroup), findsOneWidget);
      await tester.tap(find.text(t('codeWritten')));
      await tester.pumpAndSettle();
      expect(find.byType(AutofillGroup), findsNothing);
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.obscureText, isTrue);
      expect(field.enableIMEPersonalizedLearning, isFalse);
      await tester.pump(const Duration(seconds: 1));
      expect(field.controller!.text, isEmpty);
    },
  );

  testWidgets('handover backup never reports an incomplete document as saved', (
    tester,
  ) async {
    final mesh = NativeMesh()..truncated = true;
    mesh.status['enabled'] = true;
    await pumpCard(tester, mesh);
    await tester.tap(find.text(t('backupNow')));
    await tester.pumpAndSettle();
    expect(mesh.created, 1);
    expect(ui.toastText, isNot(t('backupDone')));
    ui.reset();
  });

  testWidgets('enable shows code, verifies last group, then folder step', (
    tester,
  ) async {
    final mesh = NativeMesh();
    final colors = RipploColors.resolve(
      light: false,
      accent: hexColor('#4f9cf9'),
      gradient: null,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(colors),
        home: Material(
          child: SingleChildScrollView(child: BackupCard(mesh: mesh)),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text(t('backupEnable')));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('11111 22222'), findsOneWidget);
    expect(find.byType(SelectableText), findsNothing);
    expect(mesh.copied, isNull);
    await tester.tap(find.text(t('codeCopy')));
    await tester.pump();
    expect(mesh.copied, '111112222233333444446666655555');
    await tester.tap(find.text(t('codeWritten')));
    await tester.pump();
    await tester.enterText(find.byType(TextField), '12345');
    await tester.pump();
    await tester.tap(find.text(t('continue')));
    await tester.pump();
    expect(ui.toastText, t('codeMismatch'));
    await tester.enterText(find.byType(TextField), '55555');
    await tester.pump();
    await tester.tap(find.text(t('continue')));
    await tester.pump();
    expect(find.text(t('folderTitle')), findsOneWidget);
    await tester.tap(find.text(t('chooseFolder')));
    await tester.pump();
    await tester.pump();
    await tester.pumpAndSettle();
    expect(
      mesh.created,
      1,
      reason: 'The selected folder must already have a first backup',
    );
    expect(find.text(t('backupNow')), findsOneWidget);
    await tester.tap(find.text(t('backupNow')));
    await tester.pump();
    await tester.pump();
    expect(mesh.created, 2);
    ui.reset();
  });
}
