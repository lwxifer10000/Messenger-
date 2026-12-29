// Historical method-channel contract tests only.
import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart' show FlutterError, FlutterErrorDetails;
import 'package:flutter/services.dart';
import 'package:ripplo/routing/private_routes.dart';

/// Only public addressing data and Signal ciphertext are exchanged with Android.
class NativeNostr extends PrivateRoutes {
  NativeNostr._(
    this._handle,
    this._peer, [
    this.kind = PrivateRoute.nostr,
    this.viaTor = false,
  ]);
  final bool viaTor;
  final PrivateRoute kind;
  final String _handle, _peer;
  static const _nostr = MethodChannel('messenger/nativeRoutes');
  static const _peers = MethodChannel('messenger/peerRoutes');
  MethodChannel get _channel => kind == PrivateRoute.nostr ? _nostr : _peers;

  static final _briarLink = RegExp(r'^(briar://)?[a-z2-7]{53}$');

  static Future<String> briarProbe(
    String slot, {
    String? own,
    String? peer,
    bool listen = false,
  }) async {
    if ((own == null) != (peer == null) ||
        (peer != null &&
            (!_briarLink.hasMatch(peer) ||
                !_briarLink.hasMatch(own!) ||
                peer.replaceFirst('briar://', '') ==
                    own.replaceFirst('briar://', '')))) {
      throw const FormatException('link');
    }
    final result = await _peers
        .invokeMethod<Object>(peer == null ? 'briarLink' : 'briarCheck', {
          'slot': slot,
          'route': 'briar',
          'tor': true,
          'listen': listen,
          'own': own,
          'peer': peer,
        })
        .timeout(Duration(seconds: peer == null ? 60 : 185));
    if (peer == null && result is String && _briarLink.hasMatch(result)) {
      return result;
    }
    if (peer != null && result == true) return own!;
    throw StateError('handshake');
  }

  static Future<String> identity(
    String slot,
    PrivateRoute route, {
    bool tor = false,
  }) async {
    if (route == PrivateRoute.session || (tor && route != PrivateRoute.briar)) {
      throw const FormatException('route');
    }
    if (route == PrivateRoute.nostr) return publicKey(slot);
    final value = await _peers.invokeMethod<String>('public', {
      'slot': slot,
      'route': route.name,
      'tor': tor,
    });
    if (value == null || !_validBriarPeer(value, tor)) {
      throw const FormatException('identity');
    }
    return value;
  }

  static bool _validBriarPeer(String value, bool tor) => RegExp(
    tor
        ? r'^[0-9a-f]{64}[.][0-9a-f]{64}[.][a-z2-7]{56}$'
        : r'^[0-9a-f]{64}[.][0-9a-f]{64}$',
  ).hasMatch(value);

  static Future<String?> wifiAddress(String slot) => _peers
      .invokeMethod<String>('wifiAddress', {'route': 'briar', 'slot': slot})
      .timeout(const Duration(seconds: 3));

  static Future<NativeNostr> pair(
    String slot,
    PrivateRoute route,
    String own,
    String peer,
    String ip, {
    bool tor = false,
    bool automatic = false,
  }) async {
    if (route != PrivateRoute.briar ||
        (tor && ip.isNotEmpty) ||
        !_validBriarPeer(own, tor) ||
        !_validBriarPeer(peer, tor) ||
        peer.split('.').first == own.split('.').first ||
        peer == own) {
      throw const FormatException('peer');
    }
    final handle = await _peers.invokeMethod<String>('open', {
      'slot': slot,
      'route': route.name,
      'tor': tor,
      'own': own,
      'peer': peer,
      'ip': ip,
      if (automatic) 'automatic': true,
    });
    if (handle == null || handle.isEmpty) throw StateError('unavailable');
    return NativeNostr._(handle, peer, route, tor);
  }

  static final _key = RegExp(r'^[0-9a-f]{64}$');

  @override
  List<PrivateRoute> get routes => [kind];
  @override
  bool sameMailbox(PrivateRoutes other) =>
      other is NativeNostr &&
      other.kind == kind &&
      other._peer.split('.').first == _peer.split('.').first;

  static Future<String> publicKey(String slot) async {
    final key = await _nostr.invokeMethod<String>('public', {'slot': slot});
    if (key == null || !_key.hasMatch(key)) throw const FormatException('key');
    return key;
  }

  static Future<NativeNostr> open(
    String slot,
    String own,
    String relay,
    String peer,
    bool authenticate, {
    bool tor = false,
  }) async {
    final addresses = relay.split(';').map((e) => e.trim()).toList();
    if (!_key.hasMatch(slot) ||
        !_key.hasMatch(own) ||
        !_key.hasMatch(peer) ||
        peer == own ||
        relay.length > 512 ||
        addresses.length > 3) {
      throw const FormatException('address');
    }
    final unique = <Uri>{};
    for (final address in addresses) {
      final url = Uri.tryParse(address);
      if (url == null ||
          url.scheme != 'wss' ||
          url.host.isEmpty ||
          url.userInfo.isNotEmpty ||
          url.hasQuery ||
          url.hasFragment ||
          url.port > 65535 ||
          url.hasPort && url.port == 0 ||
          !unique.add(url)) {
        throw const FormatException('address');
      }
    }
    final opening = _nostr.invokeMethod<String>('open', {
      'slot': slot,
      'own': own,
      'relay': addresses.join(';'),
      'peer': peer,
      'auth': authenticate,
      if (tor) 'tor': true,
    });
    final handle = await opening.timeout(
      const Duration(seconds: 20),
      onTimeout: () {
        // Android assigns a unique handle per open, even after a retry.
        unawaited(
          opening
              .then<void>((lateHandle) {
                if (lateHandle != null && lateHandle.isNotEmpty) {
                  NativeNostr._(lateHandle, peer).close();
                }
              })
              .catchError((Object _) {}),
        );
        throw TimeoutException('Nostr open');
      },
    );
    if (handle == null || handle.isEmpty) throw StateError('unavailable');
    return NativeNostr._(handle, peer, PrivateRoute.nostr, tor);
  }

  @override
  void close() {
    if (closed) return;
    super.close();
    unawaited(
      _channel.invokeMethod<void>('close', {'handle': _handle}).catchError((
        Object error,
      ) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: StateError('native route close: ${error.runtimeType}'),
          ),
        );
      }),
    );
  }

  @override
  Future<Map> exchange(
    PrivateRoute route,
    String action,
    String data,
    bool Function() current,
  ) async {
    if (closed || !current() || route != kind) {
      throw const FormatException('inactive');
    }
    final result = await _channel
        .invokeMethod<Object>(action, {
          'handle': _handle,
          if (kind != PrivateRoute.nostr) 'route': kind.name,
          if (action == 'send') 'frame': base64Decode(data),
          if (action == 'consume' || action == 'defer') 'digest': data,
        })
        .timeout(Duration(seconds: viaTor ? 60 : 20));
    if (closed || !current()) throw const FormatException('expired');
    final nativePage = kind == PrivateRoute.nostr && result is Map
        ? result
        : null;
    final frames = nativePage == null ? result : nativePage['packets'];
    if (action == 'read' && frames is List && frames.length <= 8) {
      final packets = <String>[];
      for (final bytes in frames) {
        if (bytes is! Uint8List ||
            bytes.isEmpty ||
            bytes.length > 14000 ||
            bytes.first != 1) {
          throw const FormatException('frame');
        }
        packets.add(base64Encode(bytes));
      }
      return {
        'packets': packets,
        if (nativePage?['older'] == true) 'older': true,
      };
    }
    if (result != true || action == 'read') {
      throw const FormatException('failed');
    }
    return const {'ok': true};
  }
}

/// Each native transport owns its own handle. All share Messenger's outbox.
class NativeRouteSet extends PrivateRoutes {
  final Map<PrivateRoute, NativeNostr> _links = {};

  // A restart on just one phone rotates its ephemeral Onion address.
  // Keep the local listener and both previously authenticated pins.
  Future<void> moveBriarOnion(String peer) async {
    final link = _links[PrivateRoute.briar];
    if (closed ||
        link == null ||
        link.closed ||
        !link.viaTor ||
        !NativeNostr._validBriarPeer(peer, true) ||
        peer.substring(0, 129) != link._peer.substring(0, 129)) {
      throw const FormatException('unpaired onion');
    }
    final ok = await NativeNostr._peers
        .invokeMethod<bool>('moveOnion', {
          'handle': link._handle,
          'route': 'briar',
          'host': peer.split('.').last,
        })
        .timeout(const Duration(seconds: 5));
    if (ok != true || link.closed) throw StateError('inactive');
  }

  @override
  List<PrivateRoutes> get inboxes => [
    for (final route in routes) _links[route]!,
  ];

  @override
  void wakeNostr({bool recovery = false}) =>
      _links[PrivateRoute.nostr]?.wakeNostr(recovery: recovery);

  @override
  void expectFileWindow() => _links[PrivateRoute.nostr]?.expectFileWindow();

  NativeRouteSet(NativeNostr first) {
    add(first);
  }
  bool get viaTor =>
      _links.isNotEmpty && _links.values.every((link) => link.viaTor);
  bool usesTor(PrivateRoute route) => _links[route]?.viaTor == true;
  void add(
    NativeNostr link, {
    bool optionalOnion = false,
    bool upgradeLan = false,
  }) {
    if (upgradeLan) {
      final old = _links[PrivateRoute.briar];
      if (!optionalOnion ||
          closed ||
          old == null ||
          old.closed ||
          old.viaTor ||
          link.closed ||
          link.kind != PrivateRoute.briar ||
          !link.viaTor ||
          link._peer.substring(0, 129) != old._peer) {
        throw const FormatException('unpaired upgrade');
      }
      // Only replace the LAN handle after the new listener opened with both
      // pinned keys. Keep the Nostr mailbox and its retry schedule intact.
      _links[PrivateRoute.briar] = link;
      forgetRetry(PrivateRoute.briar);
      old.close();
      return;
    }
    if (_links.isNotEmpty &&
        viaTor != link.viaTor &&
        !(optionalOnion &&
            link.kind == PrivateRoute.briar &&
            link.viaTor &&
            _links.containsKey(PrivateRoute.nostr)) &&
        !(optionalOnion &&
            link.kind == PrivateRoute.nostr &&
            !link.viaTor &&
            usesTor(PrivateRoute.briar))) {
      throw StateError('transport policy');
    }
    if (closed || _links.containsKey(link.kind)) {
      throw StateError('already configured');
    }
    _links[link.kind] = link;
    if (link.kind == PrivateRoute.nostr) wakeNostr();
  }

  void remove(PrivateRoute kind) {
    _links.remove(kind)?.close();
    forgetRetry(kind);
  }

  @override
  List<PrivateRoute> get routes => [
    PrivateRoute.briar,
    PrivateRoute.nostr,
  ].where(_links.containsKey).toList();
  @override
  bool sameMailbox(PrivateRoutes other) => _links.values.any(
    (item) => other is NativeRouteSet
        ? other.sameMailbox(item)
        : item.sameMailbox(other),
  );
  @override
  Future<Map> exchange(
    PrivateRoute route,
    String action,
    String data,
    bool Function() current,
  ) async {
    final link = _links[route];
    if (link == null || closed) throw const FormatException('inactive');
    return link.exchange(route, action, data, current);
  }

  @override
  void close() {
    super.close();
    for (final link in _links.values) {
      link.close();
    }
    _links.clear();
  }
}
