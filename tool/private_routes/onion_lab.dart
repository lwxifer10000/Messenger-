import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../test/support/retired/onion_link.dart';

// Run only against the isolated TestingTorNetwork created by the lab.
Future<void> main(List<String> args) async {
  final control = await Socket.connect(InternetAddress.loopbackIPv4, 39408);
  final lines = StreamIterator(
    control
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter()),
  );
  Future<String> command(String line) async {
    control.write('$line\r\n');
    await control.flush();
    String? value;
    while (await lines.moveNext().timeout(const Duration(seconds: 5))) {
      final response = lines.current;
      if (!response.startsWith('250')) throw StateError('Tor control error');
      value ??= response.substring(4);
      if (response[3] == ' ') return value;
    }
    throw StateError('Tor control disconnected');
  }

  var saved = 0;
  final receiver = OnionLink((peer, data) async {
    if (peer != 'sender' || data.length != 1 || data.single != saved + 1) {
      throw StateError('unexpected packet');
    }
    saved++;
    return Uint8List.fromList([saved]);
  });
  final sender = OnionLink((_, _) async => null);
  try {
    final cookie = await File(
      '${args.single}/8/control_auth_cookie',
    ).readAsBytes();
    await command(
      'AUTHENTICATE ${cookie.map((b) => b.toRadixString(16).padLeft(2, '0')).join()}',
    );
    if (await command('GETCONF TestingTorNetwork') != 'TestingTorNetwork=1') {
      throw StateError('isolated Tor required');
    }
    await receiver.start((port) async {
      final result = await command(
        'ADD_ONION NEW:ED25519-V3 Flags=DiscardPK Port=443,127.0.0.1:$port',
      );
      return result.substring('ServiceID='.length);
    });
    final offer = receiver.offer('sender')!;
    sender.learn('receiver', offer);
    Future<bool> exchange(int n) async {
      final response = await sender.exchange(
        'receiver',
        39309,
        Uint8List.fromList([n]),
      );
      return response?.single == n;
    }

    for (var attempt = 0; attempt < 10; attempt++) {
      if (await exchange(1)) break;
      if (saved != 0) throw StateError('receipt lost');
      await Future<void>.delayed(Duration(seconds: 3 + attempt * 2));
    }
    if (saved != 1) throw StateError('first exchange');
    sender.networkChanged();
    receiver.networkChanged();
    if (!await exchange(2) || saved != 2) throw StateError('handover');
    receiver.forget('sender');
    if (await exchange(3) || saved != 2) throw StateError('revocation');
    await command('DEL_ONION ${offer.substring(0, 56)}');
    stdout.writeln('PASS Messenger OnionLink: exchange, reconnect, revocation');
  } finally {
    receiver.close();
    sender.close();
    control.destroy();
    await lines.cancel();
  }
}
