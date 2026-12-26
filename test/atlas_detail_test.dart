import 'dart:async';
import 'package:ripplo/core/app_instances.dart' as api;
import 'package:ripplo/crypto/database_vault.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart' as bridge;
import 'package:ripplo/translations.dart';
import 'services/sec_mesh.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/services.dart' show MethodChannel;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/services/atlas_tiles.dart';
import 'package:ripplo/ui/components/offline_atlas.dart';
import 'package:ripplo/ui/shared_widgets.dart';

import 'support/pump_screen.dart';

class Reply extends Stream<List<int>> implements HttpClientResponse {
  final String text;
  Reply(this.text);
  @override
  int get statusCode => 200;
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream.value(utf8.encode(text)).listen(
    onData,
    onDone: onDone,
    onError: onError,
    cancelOnError: cancelOnError,
  );
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class Request implements HttpClientRequest {
  @override
  void abort([Object? exception, StackTrace? stackTrace]) {
    client.aborted = true;
  }

  final FakeClient client;
  final Uri url;
  Request(this.client, this.url);
  @override
  bool followRedirects = false;
  @override
  Future<HttpClientResponse> close() async {
    if (!client.allowed) client.sentAfterOptOut.add(url.path);
    return Reply(
      url.path == '/planet'
          ? jsonEncode({
              'tiles': [
                'https://tiles.openfreemap.org/planet/example/{z}/{x}/{y}.pbf',
              ],
            })
          : 'abc',
    );
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class FakeClient implements HttpClient {
  bool aborted = false;
  bool allowed = true;
  final sentAfterOptOut = <String>[];
  @override
  Duration? connectionTimeout;
  @override
  String? userAgent;
  @override
  void close({bool force = false}) {}
  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    if (url.path != '/planet') allowed = false;
    return Request(this, url);
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  test(
    'atlas cancels tile request if privacy changes during connection',
    () async {
      final client = FakeClient();
      await HttpOverrides.runZoned(() async {
        await expectLater(
          AtlasDownload(() => client.allowed).fetch((x: 101, y: 101)),
          throwsFormatException,
        );
        expect(client.sentAfterOptOut, isEmpty);
        expect(client.aborted, isTrue);
      }, createHttpClient: (_) => client);
    },
  );
  testWidgets('settings offer download only with a permitted profile', (
    tester,
  ) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => null,
    );
    bridge.mesh = SecMesh();
    api.core.dbOrNull = Db(MemoryRawStore(), Vault(Uint8List(32)));
    final s = api.state;
    final initial = s.settings['securityProfile'];
    final ready = s.ready;
    addTearDown(() {
      s.settings['securityProfile'] = initial;
      s.ready = ready;
      api.core.dbOrNull = null;
    });
    s.ready = true;
    for (final profile in ['balanced', 'maximum']) {
      s.settings['securityProfile'] = profile;
      await pumpScreen(
        tester,
        ListView(children: [AtlasSettings(key: ValueKey(profile))]),
        theme: Brightness.dark,
      );
      await tester.pumpAndSettle();
      expect(
        find.text(t('atlasDownload')),
        profile == 'balanced' ? findsOneWidget : findsNothing,
      );
      expect(
        find.text(t('atlasLocalOnly')),
        profile == 'maximum' ? findsOneWidget : findsNothing,
      );
      expect(tester.takeException(), isNull);
    }
  });
  test('bounded areas wrap at the dateline and stop at the poles', () {
    final cells = areaTiles((x: 0, y: 0));
    expect(cells.length, 6);
    expect(cells, contains((x: tileCount - 1, y: 0)));
    expect(areaTiles((x: 1, y: 1)).toSet().length, 9);
    expect(
      const AtlasCamera(
        Offset(.5, .5),
        16,
      ).move(Offset.zero, Offset.zero, 12).zoom,
      20,
    );
  });
  test(
    'bad geometry and truncated bundles cannot replace saved areas',
    () async {
      expect(
        () => parseAtlasTile((x: 0, y: 0), Uint8List.fromList([26, 55, 1])),
        throwsFormatException,
      );
      await expectLater(decodeArea(Uint8List(7)), throwsFormatException);
      await expectLater(decodeArea(Uint8List(8)), throwsFormatException);
      await expectLater(
        AtlasDownload(() => false).fetch((x: 0, y: 0)),
        throwsFormatException,
      );
    },
  );
  const sample = String.fromEnvironment('ATLAS_SAMPLE');
  if (sample.isNotEmpty) {
    testWidgets('render real offline urban vector tiles', (tester) async {
      final tiles = (await tester.runAsync(
        () => decodeArea(File(sample).readAsBytesSync()),
      ))!;
      expect(tiles.length, 9);
      expect(
        tiles.expand((t) => t.features).map((f) => f.layer).toSet(),
        containsAll([
          'building',
          'transportation',
          'transportation_name',
          'poi',
          'housenumber',
        ]),
      );
      final center = tiles[4].index;
      for (final theme in [Brightness.dark, Brightness.light]) {
        await pumpScreen(
          tester,
          Builder(
            builder: (context) => CustomPaint(
              painter: AtlasPainter(
                OfflineAtlas(),
                AtlasCamera(
                  Offset(
                    (center.x + .5) / tileCount,
                    (center.y + .5) / tileCount,
                  ),
                  16.7,
                ),
                const [],
                null,
                null,
                null,
                context.rc,
                detail: tiles,
              ),
            ),
          ),
          theme: theme,
        );
        expect(tester.takeException(), isNull);
      }
    });
  }
}
