// Integration test against upstream SimpleX Chat and a private loopback SMP server.
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:ripplo/simplex/chat.dart';
import '../../test/support/retired/native_simplex.dart';

Future<T> until<T>(Future<T?> Function() get) async {
  for (var n = 0; n < 100; n++) {
    final value = await get();
    if (value != null) return value;
    await Future<void>.delayed(const Duration(milliseconds: 150));
  }
  throw StateError('Timed out waiting for SimpleX');
}

Future<void> main(List<String> args) async {
  final smp = File(args[1]).readAsStringSync().trim();
  if (!RegExp(r'^smp://[^@]+@127\.0\.0\.1:[0-9]+$').hasMatch(smp)) {
    throw StateError('Local SMP only');
  }
  final dir = await Directory.systemTemp.createTemp('messenger-smp');
  final random = Random.secure();
  Future<SimplexChat> make(String name) async {
    final key = List.generate(
      32,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final native = await NativeSimplex.open(
      '${dir.path}/$name',
      key,
      library: args.first,
    );
    final chat = SimplexChat(native);
    final terms = await chat.prepare();
    if (terms.providers.isEmpty) throw StateError('No operators');
    await chat.create(name);
    await chat.start();
    final groups =
        (await native.command('/_servers 1'))['result']['userServers'] as List;
    for (final group in groups) {
      for (final server in group['smpServers']) {
        server['enabled'] = false;
      }
    }
    groups.singleWhere((g) => g['operator'] == null)['smpServers'] = [
      {
        'server': smp,
        'preset': false,
        'enabled': true,
        'roles': {},
        'deleted': false,
      },
    ];
    final setup = await native.command('/_servers 1 ${jsonEncode(groups)}');
    if (setup['result']?['type'] != 'cmdOk') {
      throw StateError('Server setup failed');
    }
    return chat;
  }

  try {
    final a = await make('Mara');
    final b = await make('Ion');
    final offer = await a.invite();
    final link = offer.link;
    if (!Uri.decodeFull(link).contains('127.0.0.1')) {
      throw StateError('Not a local invitation');
    }
    final joined = await b.join(link);
    Future<int> contact(SimplexChat user) => until(() async {
      await user.changed();
      return (await user.contacts()).firstOrNull?.id;
    });
    final ma = await contact(a);
    final ion = await contact(b);
    if ((await a.contacts()).single.connection != offer.connection ||
        (await b.contacts()).single.connection != joined) {
      throw StateError('Connection changed');
    }
    const text = 'Bună 👋\n/_stop "șț"';
    Future<SxText> delivered(SimplexChat user, int contact, String msg) =>
        until(() async {
          await user.changed();
          final matches = (await user.history(
            contact,
          )).where((e) => !e.mine && e.body == msg);
          return matches.isEmpty ? null : matches.single;
        });
    await a.send(ma, text);
    final received = await delivered(b, ion, text);
    await b.read(ion, [received.id]);
    stdout.writeln('PASS invitation, encrypted Unicode chat, read status');
    await b.stop();
    await a.send(ma, 'M1.offline');
    await until(() async {
      await a.changed();
      final sent = (await a.history(
        ma,
      )).where((m) => m.body == 'M1.offline').single;
      return sent.status == 'sndSent' ? true : null;
    });
    await a.stop();
    await b.start();
    await delivered(b, ion, 'M1.offline');
    final page = await b.packets(ion, 0);
    if (page.frames.single != 'offline' ||
        (await b.packets(ion, page.cursor)).frames.isNotEmpty) {
      throw StateError('Cursor failed');
    }
    await b.stop();
    stdout.writeln('PASS SMP store and forward with sender stopped');
  } finally {
    await dir.delete(recursive: true);
  }
  exit(0);
}
