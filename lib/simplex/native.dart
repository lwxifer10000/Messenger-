import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

// The command isolate owns the controller for its entire lifetime. Only
// chat_recv_msg_wait runs concurrently, as in the upstream mobile client.
typedef _Handle = Pointer<Void>;
typedef _String = Pointer<Utf8>;

class _Runtime {
  _Runtime(this.lib) {
    using((arena) {
      final opts = ['messenger', '+RTS', '-A16m', '-H32m', '-xn', '-RTS'];
      final argc = arena<Int32>()..value = opts.length;
      final argv = arena<_String>(opts.length + 1);
      for (var i = 0; i < opts.length; i++) {
        argv[i] = opts[i].toNativeUtf8(allocator: arena);
      }
      argv[opts.length] = nullptr;
      final args = arena<Pointer<_String>>()..value = argv;
      lib.lookupFunction<
        Void Function(Pointer<Int32>, Pointer<Pointer<_String>>),
        void Function(Pointer<Int32>, Pointer<Pointer<_String>>)
      >('hs_init_with_rtsopts')(argc, args);
    });
  }

  final DynamicLibrary lib;
  final controllers = <String, _Handle>{};
  late final _open = lib
      .lookupFunction<
        _String Function(_String, _String, _String, Pointer<_Handle>),
        _String Function(_String, _String, _String, Pointer<_Handle>)
      >('chat_migrate_init');
  late final _send = lib
      .lookupFunction<
        _String Function(_Handle, _String),
        _String Function(_Handle, _String)
      >('chat_send_cmd');
  late final _recv = lib
      .lookupFunction<
        _String Function(_Handle, Int32),
        _String Function(_Handle, int)
      >('chat_recv_msg_wait');

  Map _take(_String ptr) {
    if (ptr == nullptr) throw const FormatException();
    try {
      final s = ptr.toDartString();
      return s.isEmpty ? const {} : jsonDecode(s) as Map;
    } finally {
      malloc.free(ptr);
    }
  }

  void open(String path, String key) {
    if (controllers.containsKey(path)) return;
    using((arena) {
      _String str(String s) => s.toNativeUtf8(allocator: arena);
      final out = arena<_Handle>()..value = nullptr;
      final password = str(key);
      try {
        final migration = _take(_open(str(path), password, str('yesUp'), out));
        if (migration['type'] != 'ok' || out.value == nullptr) {
          throw const FormatException();
        }
        controllers[path] = out.value;
      } finally {
        password
            .cast<Uint8>()
            .asTypedList(key.length)
            .fillRange(0, key.length, 0);
      }
    });
  }

  Map run(String path, String? command) {
    final ctrl = controllers[path]!;
    if (command != null) {
      return using(
        (arena) => _take(_send(ctrl, command.toNativeUtf8(allocator: arena))),
      );
    }
    // Drain bounded batches. History comes from the encrypted store, never
    // directly from an event, so reconnects cannot duplicate a chat item.
    var changed = false;
    for (var i = 0; i < 64; i++) {
      if (_take(_recv(ctrl, 1000)).isEmpty) break;
      changed = true;
    }
    return {'changed': changed};
  }
}

void _serve((SendPort, String) config) {
  final port = ReceivePort();
  _Runtime? runtime;
  port.listen((request) {
    final (reply, path, key, command) =
        request as (SendPort, String, String?, String?);
    try {
      final engine = runtime ??= _Runtime(DynamicLibrary.open(config.$2));
      if (key != null) {
        engine.open(path, key);
        reply.send({'address': engine.controllers[path]!.address});
      } else {
        reply.send(engine.run(path, command));
      }
    } catch (_) {
      // Never pass a database path, secret, link or message into diagnostics.
      reply.send(null);
    }
  });
  config.$1.send(port.sendPort);
}

abstract interface class SimplexTransport {
  Future<Map> command(String command);
  Future<bool> drain();
}

// A blocking wait must never hold up a send or database command. Pass only
// an activity signal across isolates. The durable encrypted inbox remains
// the source of truth, including after a missed signal or process restart.
void _receiveActivity((SendPort, String, int) init) {
  final (reply, library, address) = init;
  final receive = DynamicLibrary.open(library)
      .lookupFunction<
        _String Function(_Handle, Int32),
        _String Function(_Handle, int)
      >('chat_recv_msg_wait');
  final ctrl = Pointer<Void>.fromAddress(address);
  var idle = 0;
  final requests = ReceivePort();
  requests.listen((next) {
    if (next != true) {
      requests.close();
      return;
    }
    var changed = false;
    for (var i = 0; i < 64; i++) {
      // Microseconds. Coalesce bursts for at most 1 ms per extra event.
      final data = receive(
        ctrl,
        i == 0 ? (idle >= 8 ? 1500000 : 500000) : 1000,
      );
      if (data == nullptr) {
        requests.close();
        return;
      }
      final empty = data.cast<Uint8>().value == 0;
      malloc.free(data);
      if (empty) break;
      changed = true;
    }
    // The blocking wait returns immediately on traffic. Bound shutdown latency.
    idle = changed ? 0 : (idle + 1).clamp(0, 8);
    reply.send(changed);
  });
  reply.send(requests.sendPort);
}

class NativeSimplex implements SimplexTransport {
  NativeSimplex._(this._port, this._path, this._library);
  final String _library;
  late final int _address;

  Stream<void> get activity {
    final replies = ReceivePort();
    final exited = Completer<void>();
    SendPort? worker;
    var stopped = false;
    late final StreamController<void> events;
    void finish() {
      replies.close();
      if (!exited.isCompleted) exited.complete();
      if (!events.isClosed) unawaited(events.close());
    }

    Future<void> start() async {
      replies.listen((message) {
        if (message == null) {
          finish();
        } else if (message is SendPort) {
          worker = message;
          message.send(!stopped);
        } else if (message is bool && !stopped) {
          worker?.send(true);
          if (message) events.add(null);
        }
      });
      try {
        await Isolate.spawn(
          _receiveActivity,
          (replies.sendPort, _library, _address),
          debugName: 'SimpleX events',
          onExit: replies.sendPort,
          onError: replies.sendPort,
          errorsAreFatal: true,
        );
      } catch (_) {
        finish();
      }
    }

    events = StreamController<void>(
      onListen: start,
      onCancel: () {
        stopped = true;
        worker?.send(false);
        return exited.future;
      },
    );
    return events.stream;
  }

  final SendPort _port;
  final String _path;
  static Future<SendPort>? _worker;
  static Future<SendPort> _start(String library) async {
    final ready = ReceivePort();
    await Isolate.spawn(_serve, (
      ready.sendPort,
      library,
    ), debugName: 'SimpleX');
    return await ready.first as SendPort;
  }

  static Future<NativeSimplex> open(
    String path,
    String key, {
    String library = 'libsimplex.so',
  }) async {
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(key) || path.contains('\x00')) {
      throw const FormatException();
    }
    final client = NativeSimplex._(
      await (_worker ??= _start(library)),
      path,
      library,
    );
    client._address = (await client._request(key: key))['address'] as int;
    return client;
  }

  // A Dart timeout cannot cancel a queued FFI call. Never queue a second
  // copy of the same maintenance command behind a blocked worker.
  final _maintenance = <String>{};
  Future<Map> _request({String? key, String? command}) async {
    final guarded =
        command != null &&
        (command == '/reconnect' ||
            command.startsWith('/_network info ') ||
            command.startsWith('/_get chat @') ||
            command.startsWith('/_get chats '));
    if (guarded && !_maintenance.add(command)) {
      throw StateError('SimpleX maintenance pending');
    }
    try {
      return await _dispatch(key, command);
    } finally {
      if (guarded) _maintenance.remove(command);
    }
  }

  Future<Map> _dispatch(String? key, String? command) async {
    final reply = ReceivePort();
    _port.send((reply.sendPort, _path, key, command));
    final answer = await reply.first;
    if (answer is! Map) throw const FormatException();
    return answer;
  }

  @override
  Future<Map> command(String command) => _request(command: command);
  @override
  Future<bool> drain() async => (await _request())['changed'] == true;
}
