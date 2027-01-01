import '../routing/direct_peer.dart';
import '../routing/delivery_adapter.dart';
import 'live_position.dart' show LiveClock;
import 'xftp_receipt.dart';
import '../routing/private_routes.dart';
import '../routing/delivery_speed.dart';
import '../simplex/onion.dart';
import '../simplex/tor.dart';
import '../simplex/transport_policy.dart';
import '../simplex/overlay_sdk_routing.dart';
import '../simplex/android_call_provider.dart';
import '../simplex/overlay_call_negotiation.dart';
import '../simplex/overlay_media_link.dart';
import 'dart:async';
import 'package:flutter/foundation.dart' show ChangeNotifier, listEquals;
import 'group_media.dart';
import 'call_archive.dart';
import 'package:path_provider/path_provider.dart';
import 'subscription_sampler.dart';
import 'group_frames.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as c;

import '../crypto/attachment_encryption.dart';
import '../crypto/call_frame_encryption.dart';
import '../data/app_database.dart';
import '../data/bluetooth_references.dart';
import '../crypto/contact_card_codec.dart';
import '../crypto/database_vault.dart';
import '../translations.dart';
import '../simplex/chat.dart';
import '../simplex/rtc.dart';
import '../simplex/onion_audio.dart';
import '../simplex/video_window.dart';

import 'direct_call.dart';
import '../mesh/native_mesh_bridge.dart' hide mesh;
import '../mesh/mesh_packet.dart';
import '../mesh/internet_routes.dart';
import '../util/avatar_image_processing.dart';
import '../util/image_compression.dart';
import 'package:flutter/services.dart' show MethodChannel;
import '../util/byte_encoding.dart';
import '../util/js_compat.dart';
import '../util/mesh_thumbnail.dart';
import '../util/document_name.dart';
import 'direct_document.dart';
import 'media_album.dart';
import 'call_audio_engine.dart';
import 'call_feedback.dart';
import 'call_manager.dart';
import 'call_diagnostics.dart' show GroupCallDiagnostics;
import 'call_video.dart';
import 'diagnostic_log.dart';
import 'observable_collections.dart';
import 'app_state.dart';
import 'reactions.dart';

part 'messenger_messages.dart';
part 'messenger_relays.dart';
part 'moderation.dart';
part 'membership.dart';
part 'authority.dart';
part 'group_calls.dart';
part 'group_internet.dart';
part 'messenger_saved.dart';
part 'messenger_reads.dart';
part 'messenger_session_upgrade.dart';
part 'messenger_xftp.dart';
part 'xftp_series.dart';
part 'xftp_sources.dart';
part 'messenger_internet.dart';
part 'messenger_mobile.dart';
part 'mobile_maintenance.dart';
part 'mobile_diagnostics.dart';
part 'messenger_private_routes.dart';
part 'automatic_routes.dart';
part 'profile_routes.dart';
part 'messenger_invites.dart';
part 'messenger_rtc.dart';
part 'call_reserve.dart';
part 'reserve_video.dart';
part 'messenger_handover.dart';
part 'messenger_transfers.dart';
part 'messenger_nostr_files.dart';
part 'messenger_contacts.dart';

const maxText = 1000;
const maxFile = inlineFileMax;

const maxPending = 100 * 1024 * 1024;
const pendingTtl = 24 * 3600 * 1000;
const maxChunks = 700;
const maxGroup = 20; // Includes the creator.
const maxWave = 64;
const reText = 120;
const maxTokens = 30;
const maxUnsent = 1000;
const maxUsed = 200;
final tokenRe = RegExp(r'^[A-Za-z0-9_-]{11}$');
const maxScan = 20;
const maxSearch = 50;
const rings = [1, 3, 8, 255];
const maxHellos = 64;
const chunkWindow = 4;
final idRe = RegExp(r'^[0-9A-HJKMNP-TV-Z]{16}$');
final wireIdRe = RegExp(r'^[A-Za-z0-9_-]{1,64}$');
const kinds = ['image', 'video', 'voice', 'file'];
const resetGap = 10 * 60 * 1000;
const typingTag = 2;
const dlogBodyMax = 45000;
const _logTextLimit = 400000;

// Bound the decoded text while inflating, including multi-byte UTF-8 split
// between chunks. The previous length check ran only after full allocation.
class _LogText implements Sink<String> {
  final buffer = StringBuffer();

  @override
  void add(String part) {
    if (part.length > _logTextLimit - buffer.length) {
      throw const FormatException('Log too large');
    }
    buffer.write(part);
  }

  @override
  void close() {}
}

const defaultTiming = <String, int>{
  'ack': 60000,
  'chunkAck': 20000,
  'fileCheck': 12000,
  'smpPoll': 180,
  'smpRebindGap': 5000,
  'smpBackground': 2000,
  'smpReview': 15000,
  'smpHealth': 15000,
  'smpHandoff': 5000,
  'smpSnapshot': 10000,
  'smpReceiptCheck': 4000,
  'smpRetry': 120000,
  'localAck': 6000,
  'radioGrace': 3500,
  'tries': 4,
  'retry': 2000,
  'resend': 15000,
  'resendGap': 350,
  'typing': 3000,
  'typingTtl': 5000,
  'discover': 30000,
  'quiet': 10000,
  'ring': 8000,
  'quietRing': 3000,
  'helloRetry': 3000,
  'verify': 60000,
  'proof': 5000,
  'poll': 500,
};

typedef TxResult = ({bool ok, int? hops, bool error});
typedef Opened = ({String tag, Uint8List ik, Uint8List plaintext});
typedef Notice = ({String title, String body, String? chatId});
typedef Notifier = void Function(Notice n);
typedef AttFile = ({Uint8List bytes, String type, num? duration});
typedef Own = ({Uint8List bundle, Uint8List ik});

const TxResult txFail = (ok: false, hops: null, error: false);
const TxResult txError = (ok: false, hops: null, error: true);

Future<void> sleep(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

String pktId(Uint8List pkt) => hex(Uint8List.sublistView(pkt, 4, 20));

final _mimeRe = RegExp(r'^(image|video|audio)/[a-z0-9.+-]{1,40}$');

String safeMime(Object? m) {
  final base = (truthy(m) ? '$m' : '').split(';')[0].trim().toLowerCase();
  return _mimeRe.hasMatch(base) ? base : 'application/octet-stream';
}

String callSummary({
  required bool group,
  required bool video,
  required String? direction,
  required String reason,
  required int ms,
}) {
  final kind = t(
    group
        ? (video ? 'gcVideo' : 'gcVoice')
        : (video ? 'videoCall' : 'audioCall'),
  );
  return [
    kind,
    reason == 'ended'
        ? t(direction == 'in' ? 'callsIn' : 'callsOut')
        : t('call_$reason'),
    if (reason == 'ended' || ms > 0) fmtDur(ms),
  ].join(' · ');
}

String fmtDur(int ms) {
  final s = (ms / 1000).round();
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

Map<String, Object?> wireRe(Map<String, Object?> r) => {
  'id': r['id'],
  'who': r['who'],
};

Future<Vault> createVault(Mesh mesh) async {
  final k = await mesh.getDbKey();
  return Vault(k.key, insecure: k.insecure);
}

Map<String, Object?> _obj(Object? v) => Map<String, Object?>.from(v as Map);

class Me {
  Me({
    required this.ik,
    required this.tag,
    required this.id,
    required this.name,
    required this.avatar,
    required this.avVer,
    required this.card,
  });

  final Uint8List ik;
  final Uint8List tag;
  final String id;
  final String name;
  final String avatar;
  final String avVer;
  final Uint8List card;
}

class CoreAudio {
  const CoreAudio({
    required this.supported,
    required this.create,
    this.ensureMic,
  });

  final bool Function() supported;
  final Future<CallAudio> Function() create;
  final Future<void> Function()? ensureMic;
}

Future<CallAudio> _createAudio() => createAudio();

const defaultAudio = CoreAudio(supported: audioSupported, create: _createAudio);

class DiscoverRound {
  DiscoverRound(this.id, this.quiet, this.finish);

  final String id;
  final int quiet;
  final void Function() finish;
  bool dead = false;
  Timer? quietTimer;

  void bump() {
    if (!dead) return;
    quietTimer?.cancel();
    quietTimer = Timer(Duration(milliseconds: quiet), finish);
  }

  void settle() {
    dead = true;
    bump();
  }
}

abstract class _Base {
  final DeliveryAdapter? relayAdapter;
  final _buses = <RelayBus>[];
  final _relayMembers = <String, (Contact, String)>{};
  Timer? _relayTimer;
  int _relayEpoch = 0;
  bool relayConnected(String id) => _relayFor(id) != null;
  bool _onlinePeer(String id) => p2pConnected(id) || relayConnected(id);

  final _peers = <String, List<DirectPeer>>{};
  DirectPeer? _peer(String id, {bool? cellular}) => _peers[id]
      ?.where(
        (link) =>
            link.connected && (cellular == null || link.cellular == cellular),
      )
      .firstOrNull;
  bool p2pConnected(String id) => _peer(id) != null;
  bool p2pPending(String id) =>
      _peers[id]?.any((link) => !link.connected && !link.closed) == true;
  bool canPairDirect(String id) =>
      DirectPeer.loopbackEnabled &&
      (_peers[id]?.length ?? 0) < 2 &&
      !p2pPending(id);
  void disconnectPeer(String id) {
    for (final link in _peers.remove(id) ?? <DirectPeer>[]) {
      link.close();
    }
  }

  void _stopPeers() {
    for (final id in _peers.keys.toList()) {
      disconnectPeer(id);
    }
  }

  Future<String> pairDirect(
    String id, {
    InternetAddress? host,
    String? token,
  }) async {
    final c = contactOf(id);
    if (c == null || c.ik == null || !canPairDirect(id)) {
      throw StateError('contact');
    }
    final ik = c.ik!;
    final session = _delivery;
    bool authorized() =>
        identical(session, _delivery) &&
        !session.closed &&
        !_suspendTraffic &&
        state.ready &&
        !state.devCrypto &&
        !state.insecureStorage &&
        !state.settings.maximum &&
        !internet.radioOnly &&
        identical(c, contactOf(id)) &&
        c.ik == ik &&
        c.identityVerified &&
        consented(c);
    if (!authorized()) throw StateError('unavailable');
    late final DirectPeer link;
    link = DirectPeer(
      authorized: authorized,
      changed: () {
        if (link.closed) {
          session.peerLost(link);
          final list = _peers[id];
          if (list != null && list.remove(link) && list.isEmpty) {
            _peers.remove(id);
          }
        }
        if (session.closed) return;
        state.touch();
        if (link.connected) {
          resendFor(id);
          fire(_sendReads(id));
        }
      },
      receive: (payload) => _acceptSealed(c, ik, link, payload),
    );
    (_peers[id] ??= []).add(link);
    try {
      final key = await mesh.signalProof(
        unb64(ik),
        utf8('Messenger/direct/invite/v1/contact-bound'),
        host != null ? me.tag : tagOf(c),
        host != null ? tagOf(c) : me.tag,
      );
      if (host != null) return await link.invite(host, key);
      await link.join(token!.trim(), key);
      return '';
    } catch (_) {
      link.close();
      rethrow;
    }
  }

  Future<void> _acceptSealed(
    Contact c,
    String ik,
    SealedLink link,
    Uint8List payload,
  ) async {
    enqueue(() async {
      if (!link.connected) return;
      final r = await mesh.signalOpen(payload);
      if (!link.connected || b64(r.ik) != ik || r.tag != hex(tagOf(c))) {
        return;
      }
      final body = jsonDecode(unutf8(r.plaintext));
      if (body is! Map) return;
      if (body['t'] == 'fileState' || body['t'] == 'fileCheck') {
        await _transferOpened(r, reply: link);
        return;
      }
      if (body['t'] == 'peerChunk1') {
        final bytes = unb64(body['data'] as String);
        if (bytes.length > chunkSize + 64) return;
        await onChunk(
          decodePacket(
            encodePacket(type: PacketType.data, dest: me.tag, payload: bytes),
          ),
        );
        return;
      }
      await processOpened(r, false, reply: link);
    });
    await queue;
  }

  Future<bool> _peerSend(
    Contact c,
    Map<String, Object?> body,
    bool Function() active, {
    SealedLink? selected,
  }) async {
    final link = selected ?? _peer(c.id, cellular: false) ?? _peer(c.id);
    if (link == null || !link.connected || !active()) return false;
    final packet = await buildPacket(c, body);
    return active() &&
        link.connected &&
        await link.send(decodePacket(packet).payload);
  }

  _Base({
    required this.mesh,
    this.relayAdapter,
    this.dbName = 'ripplo',
    RipploState? state,
    Notifier? notifier,
    Map<String, int> timing = const {},
    this.audio = defaultAudio,
    CallCamera? camera,
    this.raw,
    this.mobileFactory,
    this.overlaySmpProvider,
    OverlayCallProvider? overlayCallProvider,
    bool legacyRouteAdapters = true,
    this.torGateway,
    this.rtcFactory,
  }) : overlayCallProvider = overlayCallProvider ?? androidCallProvider(),
       legacyRouteAdapters = legacyRouteAdapters && !Platform.isAndroid &&
           !Platform.isIOS && !const bool.fromEnvironment('dart.vm.product'),
       state = state ?? RipploState(),
       timing = {...defaultTiming, ...timing} {
    this.notifier =
        notifier ?? (n) => fire(mesh.notify(n.title, n.body, n.chatId));
    // A configured SMP route can invite a peer, but cannot carry media
    // from an already active LAN call without a negotiated RTC session.
    bool canInviteRtc(String id) =>
        this.state.call?.status != 'active' && rtc.available(id);
    Neighbor? callLink(String id, String? node) {
      final n = neighborOf(id, node);
      // Once both people opt in, retain video on Internet instead of dropping
      // to voice-only Bluetooth when the local Wi-Fi link disappears.
      if (this.state.settings.relayOnly || rtc._carriesMedia(id) ||
          (this.state.call?['torTest'] == true &&
           this.state.call?.status != 'ended' && this.state.call?.peer == id)) { return null; }
      if (canInviteRtc(id) &&
          (calls.prefersRelay(id) ||
              n?.medium == 'ble' ||
              n?.medium == 'l2cap')) {
        return null;
      }
      if (n == null ||
          n.bridge ||
          n.medium == 'lora' ||
          bridges.contains(n.node) ||
          internet.radioOnly) {
        return null;
      }
      return n;
    }

    final Object alerts = mesh;
    calls = Calls(
      directConfig: (peer, node) {
        // Native media can negotiate independently of the Dart RTC link.
        // Never allow it to escape a protected Internet call.
        if (this.state.call?['torTest'] == true ||
            (privateOnlineCalls && rtc.owns(peer))) {
          return null;
        }
        final contact = contactOf(peer);
        if (contact == null ||
            !canCall(contact) ||
            contact.ik == null ||
            contact.conflict ||
            internet.radioOnly) {
          return null;
        }
        final other = unb64(contact.ik!);
        if (other.length != 33 || deriveIds(other).ripploId != peer) {
          return null;
        }
        final route = callLink(peer, node);
        if (route != null) {
          if (!isCallWifi(route.medium)) return null;
          return const DirectConfig(lan: true);
        }
        // Reuse the call transport only after its control link was authorized.
        final config = rtc.options(peer);
        if (config == null || !rtc.allowed(peer) || !rtc.connected) {
          return null;
        }
        return DirectConfig(lan: false, resolveIce: config.resolve);
      },
      beforeMedia: (peer, id) => rtc._wait(peer, id),
      reserveHeight: () {
        final s = rtc._session;
        if (s == null || !s.reserve || s.onion == null) return 720;
        return s.visualReady ? s.window.height : 0;
      },
      reserveVideoExhausted: () => rtc._session?.visualExhausted == true,
      videoRtt: () {
        final s = rtc._session;
        return s != null && s.reserve && s.visualReady ? s.window.rtt : 0;
      },
      reserveCodecMask: () => rtc._session?.negotiatedCodecs ?? 0,
      reserveCodecWaiting: () {
        final s = rtc._session;
        return s != null && s.codec239 && s.visualReady && (s.peerCodecMask == null || !s.localCodecKnown);
      },
      reserveCodecFeedback: () {
        final s = rtc._session;
        return s != null && s.negotiatedCodecs != 0 && s.peerCodecFeedback;
      },
      previewOnly: () {
        final s = rtc._session;
        if (s != null) {
          s.window.codecMode = s.negotiatedCodecs != 0 &&
              (calls.video?.sendingCodec ?? 0) != 0;
        }
        return s != null && s.reserve && s.onion != null &&
            (!s.visualReady || s.window.previewOnly);
      },
      reserveSlotChanged: (maxMs) {
        final s = rtc._session;
        if (s == null || !s.visualReady || !s.reserve) {
          return Future<void>.delayed(Duration(milliseconds: maxMs));
        }
        // If a receipt freed the slot during capture, wake immediately.
        return s.window.previewOnly ? s.window.waitForChange(maxMs) : Future<void>.value();
      },
      reserveDiagnostics: () {
        final s = rtc._session;
        if (s == null || !s.reserve || !s.visualReady) return const <String, int>{};
        return {...s.window.diagnostics, ...?s.visual?.receiptDiagnostics};
      },
      network: () => internet.path.name,
      allowWifiHandover: (peer) => rtc._allowsWifi(peer),
      canRepairMedia: (peer) => rtc.available(peer),
      recoverRtc: (peer, id, silence) => rtc._recover(peer, id, silence),
      onFinished: (peer, id) => rtc._finish(peer, id),
      relayAlert: alerts is RelayCallAlerts && alerts.supportsRelayAlerts
          ? (peer, id, phase, remaining) {
              final redact =
                  this.state.hidesChat(peer) ||
                  this.state.settings.privateAlerts ||
                  this.state.settings.appLock ||
                  this.state.lockedCall;
              final name = !redact && phase == 'ringing'
                  ? contactOf(peer)?.name
                  : null;
              if (phase == 'ringing' && alerts is MeshBridge) {
                fire(alerts.presentInternetCall(peer, id, name, remaining, allowLocked: _canAnswerLocked(peer)).then<void>((result) {
                  if (result == 'posted' || result == 'blocked') {
                    calls.presented(peer, id, blocked: result == 'blocked');
                  }
                }));
              } else {
                fire(alerts.relayCallAlert(peer, id, phase, name, remaining));
              }
            }
          : null,
      camera:
          camera ??
          (mesh.isNative && Platform.isAndroid ? AndroidCallCamera() : null),
      path: (id, node) {
        final n = callLink(id, node);
        if (n == null) {
          if (rtc.active(id) || canInviteRtc(id)) {
            final meter = rtc._session?.feedback;
            final measured = meter?.rttMs ?? 0;
            final rtt = measured > 0 ? measured : (rtc.activeMediaFor(id)?.rttMs ?? 0);
            return (
              medium: internet.path == InternetPath.mobile
                  ? 'mobile'
                  : 'internet',
              kbps: meter?.fast == true
                  ? relayFastBudget
                  : meter?.hdReady == true
                  ? relayHdBudget
                  : relayVideoBudget(rtt),
              rttMs: rtt,
            );
          }
          return null;
        }
        return (
          medium: n.medium,
          kbps: n.kbps.toInt(),
          rttMs: n.rttMs?.toInt() ?? 0,
        );
      },
      state: this.state,
      timing: {
        for (final e in const {
          'ring': 'callRing',
          'silence': 'callSilence',
          'hold': 'callHold',
          'warn': 'callWarn',
          'gone': 'callGone',
        }.entries)
          if (timing[e.value] != null) e.key: timing[e.value]!,
      },
      supported: () => !groupCalls.busy && audio.supported(),
      newAudio: audio.create,
      ensureMic: audio.ensureMic ?? _ensureMic,
      hasNeighbor: (id, node) =>
          callLink(id, node) != null || rtc.active(id) || canInviteRtc(id),
      checkVideoPath: (id, node) {
        final n = callLink(id, node);
        if (n != null && mesh.isNative && Platform.isAndroid) {
          fire(
            AndroidCallCamera.checkVideoPath(
              n.node,
              discover:
                  isCallBluetooth(n.medium) &&
                  this.state.call?['videoProblem'] == 'callVideoChecking',
            ),
          );
        }
      },
      sendVideo: (id, bytes, node) async {
        final n = callLink(id, node);
        if (rtc._carriesMedia(id)) return rtc._send(id, bytes);
        if (n == null) return false;
        return AndroidCallCamera.transmit(n.node, bytes);
      },
      sendMedia: (id, bytes, node) {
        if (rtc._carriesMedia(id)) {
          if (!rtc.active(id) || !rtc.connected) return false;
          fire(rtc._send(id, bytes));
          return true;
        }
        final nb = callLink(id, node);
        if (nb == null) return false;
        fire(mesh.sendApp(nb.node, bytes));
        return true;
      },
      signal: (id, body) async {
        final c = contactOf(id);
        if (c == null || truthy(c.request)) return false;
        try {
          bool valid() =>
              !_delivery.closed &&
              identical(c, contactOf(id)) &&
              canCall(c) &&
              (body['k'] != 'offer' && body['k'] != 'accept' ||
                  this.state.call?.id == body['id'] &&
                      this.state.call?.status != 'ended');
          final offering = body['k'] == 'offer';
          if (offering && body['torTest'] == true) {
            return valid() && rtc.available(id) && await rtc._signal(id, body);
          }
          // A newly discovered LAN link cannot carry the SDP exchange for
          // an existing SimpleX invitation. Keep its controls on the same lane.
          if (rtc.owns(id) && (offering || body['k'] == 'received198' ||
              body['k'] == 'presented198' || body['k'] == 'accept' ||
              body['k'] == 'end' || body['k'] == 'decline')) {
            return valid() && await rtc._signal(id, body);
          }
          final local = callLink(id, null);
          if (local != null) {
            final packet = await buildPacket(c, body);
            if (!valid()) return false;
            if ((await transmit(packet, 2500, local.node)).ok) return true;
          }
          if (!valid()) return false;
          if (rtc.owns(id)) return await rtc._signal(id, body);
          if (body['k'] == 'end' &&
              this.state.call?.id == body['id'] &&
              this.state.call?['wifiHandover'] == true &&
              rtc._allowsWifi(id) &&
              rtc.available(id)) {
            return await rtc._post(id, body);
          }
          if (offering && rtc.available(id)) return await rtc._signal(id, body);
          return false;
        } catch (_) {
          return false;
        }
      },
      notify: (id) {
        if (!silentNow) {
          this.notifier((
            title: this.state.hidesChat(id)
                ? 'Messenger'
                : contactOf(id)?.name ?? '',
            body: t('incomingCall'),
            chatId: null,
          ));
        }
      },
      log: (id, reason, ms) {
        if (contactOf(id) == null) return;
        final call = this.state.call;
        _logCall(
          id,
          reason,
          ms,
          call?.dir,
          call?['videoRequested'] == true || call?['usedVideo'] == true,
          quality: calls.finishedQuality,
          route: ms <= 0
              ? null
              : switch (call?['mediaRoute'] ?? call?['callMedium']) {
                  'lan' => 'Wi-Fi LAN',
                  'wifi-direct' => 'Wi-Fi Direct',
                  'wifi-aware' => 'Wi-Fi Aware',
                  'l2cap' || 'ble' => 'Bluetooth',
                  'mobile' =>
                    call?['viaTurn'] == true
                        ? 'TURN · ${t('routeMobile')}'
                        : t('routeMobile'),
                  'wifi' => call?['viaTurn'] == true ? 'TURN · Wi-Fi' : 'Wi-Fi',
                  'vpn' => 'VPN',
                  'ethernet' => 'Ethernet',
                  _ => call?['viaTurn'] == true ? 'TURN' : null,
                },
        );
      },
    );
  }

  void _logCall(
    String id,
    String reason,
    int ms,
    String? direction,
    bool video, {
    bool group = false,
    String? route,
    Map<String, int>? quality,
    List<String>? participants,
    List<String>? clips,
  }) {
    final text = callSummary(
      group: group,
      video: video,
      direction: direction,
      reason: reason,
      ms: ms,
    );
    final m = addMsg({
      'id': hex(random(16)),
      'chatId': id,
      'from': 'system',
      'callRecord': {
        if (group) 'group': true,
        'participants': ?participants,
        if (clips != null && clips.isNotEmpty) 'clips': clips,
        'route': ?route,
        'quality': ?quality,
        'dir': direction,
        'reason': reason,
        'ms': ms,
        'video': video,
      },
      'ts': now(),
      'status': 'received',
      'text': text,
    });
    touchChat(id, text, m.ts);
  }

  // Legacy transport adapters remain injectable for compatibility tests.
  final bool legacyRouteAdapters;
  OnlineTransportPolicy get onlineTransportPolicy => OnlineTransportPolicy(
    switch (state.settings.profile) {
      SecurityProfile.performance => TransportProfile.performance,
      SecurityProfile.balanced => TransportProfile.balanced,
      SecurityProfile.maximum => TransportProfile.maximum,
    },
  );
  // The retired desktop adapters are used by historical compatibility tests.
  // Android, iOS and release builds cannot enable them. All production online
  // media follows the selected profile, never an old direct-route preference.
  bool get privateOnlineCalls => !legacyRouteAdapters &&
      onlineTransportPolicy.requiresPrivateMedia;
  PrivateTransport? get verifiedMessageTransport => mobile.actualSmpTransport;
  // Native provider injection only; default production continues using Tor.
  final OverlaySmpProvider? overlaySmpProvider;
  // Android packages with private calls enabled supply the native provider.
  final OverlayCallProvider? overlayCallProvider;
  final TorGateway? torGateway;
  final Future<SimplexChat> Function()? mobileFactory;
  late MobileFallback mobile;
  final RtcLink Function()? rtcFactory;
  late SimplexCalls rtc;
  late final xftp = XftpTransfers._(this);
  InternetRoutes? _internet;
  InternetRoutes get internet => _internet!;
  set internet(InternetRoutes routes) => _internet = routes;
  final Mesh mesh;
  final String dbName;
  final RipploState state;
  late final Notifier notifier;
  Notifier? buzzNotifier;
  bool _autoAccept(String peer) =>
      state.settings.autoAttachments &&
      !state.insecureStorage &&
      _activeContact(peer);
  bool hasPositionRoute(String id) => _reachable(id);

  bool canSharePosition(String id) => _activeContact(id);
  bool _activeContact(String id) {
    final chat = chatOf(id);
    return !_suspendTraffic &&
        _filePeer(id) &&
        chat != null &&
        !chat.vaultHidden &&
        !chat.excluded &&
        chat['archived'] != true &&
        contactOf(id)?.request == null;
  }

  final _liveTime = LiveClock();

  Future<int> _liveClockOffset() async {
    int? reference;
    if (Platform.isAndroid && mesh.isNative) {
      try {
        reference = await const MethodChannel('messenger/chat_location')
            .invokeMethod<int>('liveClockOffset')
            .timeout(const Duration(milliseconds: 500));
      } catch (_) {}
    }
    return _liveTime.offset(now(), reference);
  }

  final _positionAcks = <(String, String, String), Completer<void>>{};

  Future<void> _positionInput(
    String id,
    Map body, {
    bool local = false,
    SealedLink? reply,
  }) async {
    if (!canSharePosition(id)) return;
    final identity = contactOf(id)!.ik!;
    final offset = await _liveClockOffset();
    if (!canSharePosition(id) || contactOf(id)?.ik != identity) return;
    final accepted = state.livePositions.receive(
      id,
      identity,
      body,
      now(),
      clockOffset: offset,
    );
    final token = body['receipt'];
    if (!local || token is! String || token.length != 32) return;
    if (!accepted && !state.livePositions.matches(id, identity, body, now())) {
      return;
    }
    if (reply != null &&
        await _peerSend(
          contactOf(id)!,
          {'t': 'locationAckV1', 'receipt': token},
          () => canSharePosition(id) && contactOf(id)?.ik == identity,
          selected: reply,
        )) {
      return;
    }
    final link = _localLink(id);
    if (link == null) return;
    final sealed = await _sealFor(
      contactOf(id)!,
      utf8(jsonEncode({'t': 'locationAckV1', 'receipt': token})),
    );
    if (canSharePosition(id) &&
        contactOf(id)?.ik == identity &&
        _localLink(id)?.node == link.node) {
      await mesh.sendApp(
        link.node,
        concat([
          Uint8List.fromList([typingTag]),
          sealed,
        ]),
      );
    }
  }

  // Never send a location through the persistent text outbox. Each sample
  // is independently authenticated and expires even if the stop is lost.
  Future<bool> sharePosition(
    String id,
    String identity, {
    required bool Function() active,
    required int timestamp,
    void Function()? onConfirmed,
    ({double lat, double lon, int accuracy})? point,
  }) async {
    bool allowed() =>
        active() &&
        canSharePosition(id) &&
        contactOf(id)?.ik == identity &&
        now() - timestamp >= -3000 &&
        now() - timestamp < 15000;
    if (!allowed()) return false;
    final offset = await _liveClockOffset();
    if (!allowed()) return false;
    final body = <String, Object?>{
      't': 'locationV1',
      'ts': timestamp + offset,
      if (point == null)
        'stop': true
      else ...{
        'lat': point.lat,
        'lon': point.lon,
        'accuracy': point.accuracy,
      },
    };
    final nearby = _localLink(id);
    Future<bool> directPosition(DirectPeer? link) async {
      if (link == null || !allowed()) return false;
      final token = hex(random(16));
      final key = (id, identity, token);
      final ack = _positionAcks[key] = Completer<void>();
      try {
        if (!await _peerSend(
          contactOf(id)!,
          {...body, 'receipt': token},
          allowed,
          selected: link,
        )) {
          return false;
        }
        await ack.future.timeout(const Duration(seconds: 2));
        if (!allowed()) return false;
        onConfirmed?.call();
        return true;
      } on TimeoutException {
        return false;
      } finally {
        _positionAcks.remove(key);
      }
    }

    final bluetooth = const {
      'ble',
      'l2cap',
      'bluetooth',
    }.contains(nearby?.medium);
    if (await directPosition(_peer(id, cellular: false))) return true;
    if (bluetooth && await directPosition(_peer(id, cellular: true))) {
      return true;
    }
    if (nearby != null && allowed()) {
      // Only a sealed, identity-bound acknowledgment counts as local receipt.
      final token = hex(random(16));
      final key = (id, identity, token);
      final ack = Completer<void>();
      final sealed = await _sealFor(
        contactOf(id)!,
        utf8(jsonEncode({...body, 'receipt': token})),
      );
      if (!allowed()) return false;
      if (_localLink(id)?.node == nearby.node) {
        _positionAcks[key] = ack;
        try {
          final write = mesh
              .sendApp(
                nearby.node,
                concat([
                  Uint8List.fromList([typingTag]),
                  sealed,
                ]),
              )
              .timeout(const Duration(seconds: 2));
          // A verified, peer-bound receipt may arrive while the Android
          // method channel still awaits completion of the local write.
          await Future.any<void>([write, ack.future]);
          await ack.future.timeout(const Duration(milliseconds: 900));
          if (!allowed()) return false;
          onConfirmed?.call();
          return true;
        } catch (_) {
          // A lost write or ACK permits one ephemeral mobile attempt below.
        } finally {
          _positionAcks.remove(key);
        }
      }
    }
    if (!bluetooth && await directPosition(_peer(id, cellular: true))) {
      return true;
    }
    if (!allowed() || !mobile.available(id)) return false;
    var submitted = false;
    await mobile._post(
      id,
      body,
      needed: allowed,
      submitted: (_, _) => submitted = true,
    );
    return submitted;
  }

  bool _filePeer(String peer) {
    final c = contactOf(peer);
    return !_delivery.closed &&
        _internet?.radioOnly == false &&
        c != null &&
        consented(c) &&
        !c.conflict &&
        c.ik != null &&
        chatOf(peer)?.type == 'direct' &&
        (c.addedVia == 'incoming' || c.cardAck);
  }

  // Transfer offers have no caption that could mention the recipient.
  void _alertOffer(String id, String label) {
    final chat = chatOf(id);
    if (silentNow ||
        chat == null ||
        chat.vaultHidden ||
        chat.excluded ||
        const {'off', 'mentions'}.contains(chat.alertMode)) {
      return;
    }
    notifier((title: contactOf(id)?.name ?? '', body: t(label), chatId: id));
  }

  late final DirectDocuments documents = DirectDocuments(
    (peer, size) {
      if (!_filePeer(peer)) return null;
      final n = neighborOf(peer, contactOf(peer)?['node'] as String?);
      if (n == null) return null;
      final links = n['links'];
      bool accepts(Object? medium) =>
          permitsStream(max(size, inlineFileMax + 1), medium);
      if (accepts(n.medium) ||
          (links is List &&
              links.any((l) => l is Map && accepts(l['medium'])))) {
        return n.node;
      }
      return null;
    },
    (id, node, body) async {
      final c = contactOf(id)!;
      final envelope = await _sealFor(c, utf8(jsonEncode(body)));
      if (_delivery.closed || !identical(contactOf(id), c)) return;
      await mesh.sendApp(
        node,
        concat([
          Uint8List.fromList([typingTag]),
          envelope,
        ]),
      );
    },
    (id) => _alertOffer(id, 'streamIncoming'),
    options: (peer) =>
        _filePeer(peer) && rtc.available(peer) ? rtc._fileOptions(peer) : null,
    alertPhoto: (id) => _alertOffer(id, 'notifPhoto'),
    autoAccept: _autoAccept,
    storePrivate: (offer, id, key) async {
      final peer = offer.peer;
      final mid = '$peer.${offer.id}';
      if (await db.hasMsg(mid) ||
          !identical(documents.current, offer) ||
          !_autoAccept(peer) ||
          unsent.contains(mid)) {
        return false;
      }
      await receive(
        {
          'id': mid,
          'chatId': peer,
          'from': peer,
          'localFile': id,
          'localKey': b64(key),
          if (offer.askRead && _readsAllowed(peer)) 'askRead': true,
          if (offer.internet) ...{
            'viaInternet': true,
            'deliveryRoute': 'internet',
          },
          'att': {
            'kind': 'file',
            'name': offer.name,
            'size': offer.size,
            'mime': 'application/octet-stream',
          },
        },
        offer.name,
        t('notifAttachment'),
      );
      return state
              .msgs(peer)
              ?.any((m) => m.id == mid && !m.unsent && m['localFile'] == id) ==
          true;
    },
    storePhoto: _storeChatPhoto,
    readsAllowed: _readsAllowed,
    onVisible: (peer, id) {
      final chat = chatOf(peer);
      if (chat == null || !_readsAllowed(peer) || !_msgWireId(id)) return;
      _queueReads(chat, {id});
      fire(persistChat(chat));
    },
    post: (peer, body) => mobile._post(peer, body),
    createLink: (token) => rtcFactory?.call() ?? AndroidRtcLink.file(token),
  );
  // The transfer already authenticated every block. Save the normal image
  // record directly instead of starting a second local mesh transmission.
  Future<bool> _storeChatPhoto(
    TransferOffer offer,
    String mime,
    Uint8List bytes,
  ) async {
    final peer = offer.peer;
    final session = _delivery;
    final mid = offer.incoming ? '$peer.${offer.id}' : offer.id;
    bool valid() =>
        !session.closed &&
        identical(session, _delivery) &&
        identical(documents.current, offer) &&
        _filePeer(peer) &&
        !unsent.contains(mid);
    if (!valid() ||
        bytes.isEmpty ||
        bytes.length > maxFile ||
        !(offer.photo || offer.albumVideo) ||
        !offer.internet ||
        await db.hasMsg(mid)) {
      return false;
    }
    final aid = hex(random(16));
    final storage = db;
    await storage.putBin('blobs', aid, bytes);
    if (!valid()) {
      await storage.del('blobs', aid);
      return false;
    }
    final kind = offer.albumVideo ? 'video' : 'image';
    final photo = addMsg({
      'album': ?offer.album,
      if (offer.askRead && _readsAllowed(peer)) 'askRead': true,
      'id': mid,
      'chatId': peer,
      'ts': now(),
      'from': offer.incoming ? peer : 'me',
      'status': offer.incoming ? 'received' : 'delivered',
      'viaInternet': true,
      'deliveryRoute': 'internet',
      if (!offer.incoming) ...{
        'total': 1,
        'delivered': 1,
        'undelivered': <String>[],
        'progress': 1,
      },
      'att': {
        'attId': aid,
        'kind': kind,
        'mime': mime,
        'size': bytes.length,
        'bytes': bytes,
      },
    });
    try {
      await storage.waitForMessage(mid);
    } catch (_) {
      state.msgs(peer)?.removeWhere((m) => m.id == mid);
      await storage.del('blobs', aid);
      rethrow;
    }
    if (valid()) {
      if (offer.incoming) {
        _awaitVisibility(photo);
        if (offer.automatic) {
          _alertOffer(
            peer,
            offer.albumVideo ? 'notifAttachment' : 'notifPhoto',
          );
        }
      } else if (offer.readByPeer &&
          photo['askRead'] == true &&
          _readsAllowed(peer)) {
        // A read can precede Android's local preview callback.
        await _commitReceipt(photo, peer, read: true);
      }
      touchChat(peer, '', photo.ts, offer.incoming ? 1 : 0, kind);
    }
    return true;
  }

  final Map<String, int> timing;
  late final groupCalls = GroupCalls._(this);
  final CoreAudio audio;
  final RawStore? raw;
  late final Calls calls;

  Db? dbOrNull;
  BluetoothReferences? bluetoothReferences;
  Db get db => dbOrNull!;
  late Me me;
  late Own own;
  int _lastPreKeyCheck = 0;

  SignalPreKeys? get _signalKeys {
    final native = mesh;
    return native is SignalPreKeys ? native as SignalPreKeys : null;
  }

  // Runs only on the local device, even when no network is available.
  Future<void> _refreshCard() async {
    if (_signalKeys == null) return;
    final time = now();
    if (time >= _lastPreKeyCheck && time - _lastPreKeyCheck < 21600000) return;
    _lastPreKeyCheck = time;
    final session = _delivery;
    final updated = await mesh.signalInit();
    if (session.closed ||
        !identical(session, _delivery) ||
        !equal(own.ik, updated.ik) ||
        equal(own.bundle, updated.bundle)) {
      return;
    }
    own = updated;
    loadMe(me.name, me.avatar);
  }

  // Atomic native snapshot. Bit 5 indicates a valid session, bit 4 the
  // one-time key, lower bits the most recent sent/received SPQR evidence.
  Future<int> liveEvidence(String id) async {
    final native = mesh;
    if (native is! SignalEvidence) return await singleUsed(id) ? 16 : 0;
    final peer = contactOf(id);
    final ik = peer?.ik;
    final session = _delivery;
    bool valid() =>
        peer != null &&
        ik != null &&
        identical(contactOf(id), peer) &&
        peer.ik == ik &&
        !peer.conflict &&
        !truthy(peer.request) &&
        !state.devCrypto &&
        !state.lockedCall &&
        identical(session, _delivery) &&
        !session.closed &&
        !session.pendingResets.contains(id) &&
        !session.repairing.containsKey(id);
    if (!valid()) return 0;
    final flags = await (native as SignalEvidence).signalEvidence(unb64(ik!));
    return valid() && flags >= 32 && flags <= 63 ? flags : 0;
  }

  Future<bool> singleUsed(String id) async {
    final peer = contactOf(id);
    final native = mesh;
    final session = _delivery;
    if (native is! SignalSessionUpgrade ||
        peer == null ||
        peer.ik == null ||
        peer.conflict ||
        truthy(peer.request) ||
        session.repairing.containsKey(id) ||
        !await protectedSession(id)) {
      return false;
    }
    final ik = peer.ik!;
    final used = await (native as SignalSessionUpgrade).signalSingle(unb64(ik));
    return used &&
        identical(contactOf(id), peer) &&
        peer.ik == ik &&
        !peer.conflict &&
        !truthy(peer.request) &&
        !state.devCrypto &&
        identical(session, _delivery) &&
        !session.closed &&
        !session.pendingResets.contains(id) &&
        !session.repairing.containsKey(id);
  }

  Future<bool> protectedSession(String id) async {
    final peer = contactOf(id);
    final native = _signalKeys;
    if (native == null ||
        peer?.ik == null ||
        state.devCrypto ||
        _delivery.closed ||
        _delivery.pendingResets.contains(id)) {
      return false;
    }
    final ik = peer!.ik!;
    final valid = await native.signalProtected(unb64(ik));
    return valid &&
        identical(contactOf(id), peer) &&
        peer.ik == ik &&
        !_delivery.closed &&
        !_delivery.pendingResets.contains(id);
  }

  List<Unsub> unsubs = [];
  final _pausedInbox = <String, Future<void> Function()>{};
  final _inboxRetries = <String, Timer>{};
  Future<void> queue = Future<void>.value();
  Map<String, Map<String, Object?>> pending = {};
  List<String> tokenPending = [];
  Map<String, String> tokenUsed = {};
  Set<String> unsent = {};
  List<Map<String, Object?>> unsends = [];
  bool flushing = false;
  Future<void> _withdrawWrites = Future.value();

  Future<void> _saveWithdrawals() {
    // A receipt can arrive while a different peer is still being contacted.
    // Order writes so an old group snapshot cannot resurrect a cleared entry.
    final write = _withdrawWrites.then((_) => db.put('kv', 'unsends', unsends));
    _withdrawWrites = write.catchError((Object _) {});
    return write;
  }

  Future<void> _withdrawn(String peer, String id) async {
    for (final item in unsends) {
      if (item['id'] != id || !(item['to'] as List).remove(peer)) continue;
      unsends.removeWhere((u) => (u['to'] as List).isEmpty);
      await _saveWithdrawals();
      return;
    }
  }

  List<Map<String, Object?>> pendingLogs = [];
  bool flushingLogs = false;
  Timer? logTimer;
  bool silentNow = false;
  bool fromLora = false;
  String searchText = '';
  ObsList<Person>? peopleBase;
  DiscoverRound? discover;
  final loaded = <String>{};
  final _firstHops = <String, String>{};
  final waits = <String, ({Completer<TxResult> done, Timer timer})>{};
  final proofs =
      <String, ({String node, void Function(Uint8List mac) resolve})>{};
  final running = <String, Future<bool>>{};
  final seenIds = <String>{};
  final lastReset = <String, int>{};
  final helloCards = <String, Map<String, Object?>>{};
  final greeted = <String>{};
  final bridges = <String>{};
  final askedAt = <String, int>{};
  final byed = <String>{};
  _DeliveryQueue _delivery = _DeliveryQueue();
  final lastTyping = <String, int>{};
  final typingTimers = <String, Timer>{};

  int tm(String k) => timing[k]!;

  Contact? contactOf(String? id) => id == null ? null : state.contact(id);

  bool isFrame(Uint8List payload) =>
      payload.isNotEmpty && (payload[0] == frameTag || payload[0] == videoTag);

  bool validAvatar(Object? av) => av == '' || isAvatar(av);

  bool chunkFits(Uint8List bytes) =>
      bytes.isNotEmpty && bytes.length <= chunkSize;

  Future<Map<String, Object?>> packLog(String text) async => {
    'z': b64(gzip.encode(utf8(text))),
  };

  Future<String?> unpackLog(Map<String, Object?> body) async {
    final raw = body['raw'], z = body['z'];
    if (raw is String) return raw.length <= _logTextLimit ? raw : null;
    if (z is! String || z.length > dlogBodyMax) return null;
    try {
      final result = _LogText();
      final decoder = gzip.decoder
          .fuse(const Utf8Decoder(allowMalformed: true))
          .startChunkedConversion(result);
      final input = unb64(z);
      for (var start = 0; start < input.length; start += 512) {
        decoder.add(
          Uint8List.sublistView(input, start, min(start + 512, input.length)),
        );
      }
      decoder.close();
      return result.buffer.toString();
    } on FormatException {
      return null;
    }
  }

  Chat? chatOf(String id) {
    for (final c in state.chats) {
      if (c.id == id) return c;
    }
    return null;
  }

  Future<void> _ensureMic() async {
    if (!mesh.isNative) return;
    final p = await mesh.checkPermissions();
    final mic = p['microphone'];
    if (truthy(mic) && mic != 'granted') {
      final r = await mesh.requestPermissions();
      if (r['microphone'] != 'granted') throw StateError('mic');
    }
  }

  void enqueue(Future<void> Function() fn) {
    queue = queue
        .then((_) => fn())
        .then<void>(
          (_) {},
          onError: (Object e) {
            diagLog('inbox operation failed ${e.runtimeType}');
          },
        );
  }

  void later(int ms, void Function() fn) {
    Timer(Duration(milliseconds: ms), fn);
  }

  final _acceptTimers = <String, Timer>{};
  final _acceptSending = <String>{};
  final _inviteJobs = <String, Object>{};
  void _resumeAcceptance(Contact c);

  Future<void> persistContact(Contact c) async {
    if (identical(contactOf(c.id), c)) await db.put('contacts', c.id, c);
  }

  Future<void> persistChat(Chat c) => db.put('chats', c.id, c);

  final _receiptWrites = <String, Future<void>>{};
  final _chatRepairs = <String, Timer>{};

  // Serialize delivery and read receipts. A failed database write must leave
  // both the pending recipient list and the live outbox eligible for replay.
  Future<void> _commitReceipt(
    Msg msg,
    String peer, {
    bool read = false,
    String? relayReceipt,
    String? route,
    bool viaTor = false,
  }) {
    final session = _delivery;
    final storage = db;
    final id = msg.id;
    Future<void> save() async {
      if (session.closed || !identical(session, _delivery) || msg.unsent) {
        return;
      }
      final left = (msg.undelivered ?? const [])
          .where((x) => x != peer)
          .toList();
      final fields = <String, Object?>{
        'undelivered': left,
        'delivered': msg.total - left.length,
        if (read) 'readByPeer': true,
        if (route != null) ...{
          'deliveryRoute': route,
          if (msg.chatId == peer && relayReceipt != null)
            'relayReceipt': relayReceipt,
          'viaInternet': true,
          if (msg.chatId != peer)
            'groupRoutes': <String, Object?>{
              if (msg['groupRoutes'] is Map)
                ...(msg['groupRoutes'] as Map).cast<String, Object?>(),
              peer: {
                'route': route,
                'tor': viaTor,
                'relayReceipt': ?relayReceipt,
              },
            }
          else if (viaTor)
            'deliveredViaTor': true,
        },
        if (left.isEmpty) 'status': 'delivered',
      };
      final remove = [
        if (left.isEmpty) ...[
          'smpAt',
          'smpItems',
          'smpVia',
          'smpRejected',
          'nostrRetryAt',
          'nostrGroupAt',
          'nrFiles',
          if (msg.chatId != peer)
            ...msg.keys.where((key) => key.startsWith('viaTor_')),
        ],
        if (route != null) 'privateSubmission',
      ];
      final row = <String, Object?>{...msg, ...fields};
      for (final k in remove) {
        row.remove(k);
      }
      final att = row['att'];
      if (att is Map) {
        row['att'] = {...att}
          ..remove('bytes')
          ..remove('path');
      }
      await storage.putMsg(row);
      if (session.closed || !identical(session, _delivery) || msg.unsent) {
        return;
      }
      msg.addAll(fields);
      for (final k in remove) {
        msg.remove(k);
      }
      if (left.isEmpty && identical(state.outbox[id], msg)) {
        state.outbox.remove(id);
      }
      state.touch();
    }

    final last = _receiptWrites[id];
    final next = last == null
        ? save()
        : last.then((_) => save(), onError: (Object _) => save());
    _receiptWrites[id] = next;
    return next.whenComplete(() {
      if (identical(_receiptWrites[id], next)) _receiptWrites.remove(id);
    });
  }

  // The encrypted marker contains no preview text. Recover only a message
  // still present in the same chat and never overwrite a later read or delete.
  String get _previewPrefix => 'previewRepair/${me.id}';
  Future<void> _repairPreviews() async {
    final prefix = _previewPrefix;
    for (final key in await db.keysByPrefix('kv', prefix)) {
      try {
        final chat = chatOf(key.substring(prefix.length + 1));
        final entry = await db.get('kv', key);
        if (chat != null &&
            entry is Map &&
            entry['readOnly'] == true &&
            entry['readEpoch'] is int &&
            (entry['readEpoch'] as int) > (chat['readEpoch'] as int? ?? 0) &&
            chat.lastTs == entry['ts']) {
          chat['readEpoch'] = entry['readEpoch'];
          chat.unread = 0;
          await persistChat(chat);
        } else if (chat != null &&
            entry is Map &&
            entry['id'] is String &&
            entry['unread'] is int &&
            entry['ts'] is int &&
            (entry['readEpoch'] == null ||
                (entry['readEpoch'] is int &&
                    (entry['readEpoch'] as int) >=
                        (chat['readEpoch'] as int? ?? 0))) &&
            (chat.lastTs < (entry['ts'] as int) ||
                (entry['readEpoch'] != null &&
                    (chat.unread < (entry['unread'] as int) ||
                        (entry['readEpoch'] as int) >
                            (chat['readEpoch'] as int? ?? 0)) &&
                    (chat.lastTs == entry['ts'] ||
                        (chat.lastText.isEmpty && chat.lastKind == null))))) {
          final row = await db.get('messages', entry['id'] as String);
          if (row is Map<String, Object?> &&
              row['chatId'] == chat.id &&
              (row['ts'] == entry['ts'] ||
                  (entry['readEpoch'] != null &&
                      row['ts'] is int &&
                      (row['ts'] as int) < (entry['ts'] as int))) &&
              row['status'] == 'received' &&
              row['unsent'] != true &&
              row['reaction'] == null) {
            if (row['ts'] == entry['ts']) {
              _restoreMessagePreview(chat, [row]);
            } else if (chat.lastTs != entry['ts'] ||
                (chat.lastText.isEmpty && chat.lastKind == null)) {
              // A delayed arrival may have updated only the count after
              // a newer preview also failed. Recover its exact timestamp.
              final candidates = (await db.msgs(chat.id))
                  .where(
                    (m) =>
                        m['ts'] == entry['ts'] &&
                        m['reaction'] == null &&
                        m['unsent'] != true,
                  )
                  .toList();
              if (candidates.isNotEmpty) {
                _restoreMessagePreview(chat, candidates);
              }
            }
            if (entry['readEpoch'] is int) {
              chat['readEpoch'] = entry['readEpoch'];
            }
            chat.unread = entry['unread'] as int;
            await persistChat(chat);
          }
        }
        await db.del('kv', key);
      } catch (e) {
        diagLog('preview recovery failed ${e.runtimeType}');
      }
    }
    state.chats.sort((a, b) => b.lastTs.compareTo(a.lastTs));
  }

  Future<void> _savePreview(
    Chat chat, [
    int attempt = 0,
    String? messageId,
  ]) async {
    final session = _delivery;
    bool valid() =>
        !session.closed &&
        identical(session, _delivery) &&
        identical(chatOf(chat.id), chat);
    if (!valid()) return;
    final ts = chat.lastTs;
    final storage = db;
    final key = '$_previewPrefix/${chat.id}';
    try {
      await persistChat(chat);
      if (attempt > 0 && valid() && chat.lastTs == ts) {
        await storage.del('kv', key);
      }
    } catch (e) {
      diagLog('chat preview storage failure ${e.runtimeType}');
      if (valid() && chat.lastTs == ts) {
        try {
          // A read after a failed preview write must supersede the
          // repair marker, even if the chat table is still unavailable.
          String? repairId = messageId;
          if (repairId == null && chat.unread == 0) {
            final previous = await storage.get('kv', key);
            if (previous is Map &&
                previous['ts'] == ts &&
                previous['id'] is String) {
              repairId = previous['id'] as String;
            }
          }
          if ((repairId != null ||
                  (chat.unread == 0 && chat['readEpoch'] is int)) &&
              valid() &&
              chat.lastTs == ts) {
            await storage.put('kv', key, {
              if (repairId != null) 'id': repairId else 'readOnly': true,
              'unread': chat.unread,
              'readEpoch': chat['readEpoch'] ?? 0,
              'ts': ts,
            });
          }
        } catch (error) {
          diagLog('preview marker failed ${error.runtimeType}');
        }
      }
      if (valid() && attempt < 8) {
        _chatRepairs.putIfAbsent(
          chat.id,
          () => Timer(Duration(seconds: 1 << attempt), () {
            _chatRepairs.remove(chat.id);
            if (valid()) fire(_savePreview(chat, attempt + 1));
          }),
        );
      }
    }
  }

  Future<void> persistMsg(Msg m) {
    if (m.unsent) return Future<void>.value();
    if (Db.isPendingMessage(m)) {
      state.outbox[m.id] = m;
    } else {
      state.outbox.remove(m.id);
    }
    final att = m['att'];
    return db.putMsg({
      ...m,
      if (att is Map)
        'att': {...att}
          ..remove('bytes')
          ..remove('path'),
    });
  }

  Uint8List tagOf(Contact c) => deriveIds(unb64(c.ik!)).tag;

  String? nodeOf(String id) {
    final c = contactOf(id);
    return c != null && truthy(c.ik) ? hex(tagOf(c)) : null;
  }

  Future<void> persistTokens() =>
      db.put('kv', 'tokens', {'pending': tokenPending, 'used': tokenUsed});

  bool consented(Contact? c) =>
      c != null &&
      !truthy(c.request) &&
      (c.addedVia != 'incoming' || truthy(c['cardSent']));

  bool canCall(Contact? c) =>
      !_suspendTraffic &&
      consented(c) &&
      c?.conflict != true &&
      (!state.settings.maximum ||
          (c != null &&
              rtc._privacyRoute(c.id) &&
              mobile.paired(c.id) &&
              (mobile.torReady || rtc.owns(c.id))));

  Neighbor? neighborOf(String id, String? node) {
    final ns = state.neighbors;
    if (truthy(node)) {
      for (final n in ns) {
        if (n.node == node) return n;
      }
    }
    for (final n in ns) {
      final card = n['card'];
      if (card is Map && card['id'] == id) return n;
    }
    final cn = contactOf(id)?['node'];
    for (final n in ns) {
      if (truthy(n['node']) && n.node == cn) return n;
    }
    return null;
  }

  String? knownName(String id) {
    for (final n in state.neighbors) {
      final card = n['card'];
      if (card is Map && card['id'] == id) return card['name'] as String?;
    }
    for (final p in state.people) {
      if (p.id == id) return p.name;
    }
    return null;
  }

  String? routeChat(String f, Map<String, Object?> msg) {
    if (!msg.containsKey('g')) return f;
    final g = msg['g'];
    final chat = g is String ? chatOf(g) : null;
    return chat != null &&
            chat.type == 'group' &&
            chat.canPost(f) &&
            (!const ['msg', 'att'].contains(msg['t']) ||
                chat.acceptsEpoch(me.id, f, msg['epoch'])) &&
            (chat.members ?? const []).contains(f)
        ? g as String
        : null;
  }

  String? groupOf(String chatId) =>
      chatOf(chatId)?.type == 'group' ? chatId : null;

  String? captionOf(Object? v) =>
      v is String && v.length <= maxText && v.trim().isNotEmpty ? v : null;

  void touchChat(
    String chatId,
    String text,
    int ts, [
    int unread = 0,
    String? lastKind,
    String? messageId,
  ]) {
    final chat = chatOf(chatId);
    if (chat == null) return;
    chat['lastText'] = text;
    chat['lastKind'] = lastKind;
    chat['lastTs'] = ts;
    chat['unread'] = chat.unread + unread;
    state.chats.sort((a, b) => b.lastTs.compareTo(a.lastTs));
    fire(_savePreview(chat, 0, messageId));
  }

  Chat ensureChat(
    String id,
    String type,
    String name, [
    List<String>? members,
  ]) {
    var chat = chatOf(id);
    if (chat == null) {
      state.chats.add(
        Chat(
          state.map({
            'id': id,
            'type': type,
            'name': name,
            'lastText': '',
            'lastTs': now(),
            'unread': 0,
            'members': ?members,
          }),
        ),
      );
      chat = state.chats.last;
    } else {
      chat.name = name;
      if (members != null) chat.members = members;
    }
    fire(persistChat(chat));
    return chat;
  }

  Msg addMsg(Map<String, Object?> m) {
    final chatId = m['chatId'] as String;
    if (state.msgs(chatId) == null) state.messages[chatId] = state.list<Msg>();
    final list = state.msgs(chatId)!;
    list.add(Msg(state.map(m)));
    final out = list.last;
    fire(persistMsg(out));
    return out;
  }

  List<String> recipientsOf(String chatId) {
    var chat = chatOf(chatId);
    final peer = contactOf(chatId);
    if (truthy(peer?.request)) throw RipploError('no_chat');
    if (chat == null && peer != null) {
      chat = ensureChat(chatId, 'direct', peer.name);
    }
    if (chat == null) throw RipploError('no_chat');
    if (!chat.canPost(me.id) ||
        chat.type == 'group' &&
            (chat.members?.isEmpty != false ||
                chat.members!.any((m) => m is! String))) {
      throw RipploError('read_only');
    }
    if (peer?.conflict == true ||
        (chat.type == 'group' &&
            chat.members!.whereType<String>().any(
              (id) => contactOf(id)?.conflict == true,
            ))) {
      throw RipploError('conflict');
    }
    return chat.type == 'group'
        ? [for (final x in chat.members ?? const []) x as String]
        : [chatId];
  }

  void loadMe(String name, [String avatar = '']) {
    final ids = deriveIds(own.ik);
    me = Me(
      ik: own.ik,
      tag: ids.tag,
      id: ids.ripploId,
      name: name,
      avatar: avatar,
      avVer: avatar.isNotEmpty
          ? cut(hex(c.sha256.convert(utf8(avatar)).bytes), 0, 8)
          : '',
      card: encodeCard(name, own.bundle),
    );
    state.profile = {
      'name': name,
      'ripploId': ids.ripploId,
      'tag': hex(ids.tag),
      'avatar': avatar,
    };
    fire(mesh.setHello(b64(me.card), state.settings.hidden));
  }

  // Run before message recovery. The marker is part of the encrypted profile,
  // so restoring an older backup will also clean the incoming history.
  Future<void> _retireCarrierCopies() async {
    if (await db.get('kv', 'privacy77') == true) return;
    final retired = <String, Set<String>>{};
    final keys = await db.keysByPrefix('messages', '');
    for (var start = 0; start < keys.length; start += 32) {
      final batch = keys.getRange(start, (start + 32).clamp(0, keys.length));
      await Future.wait(
        batch.map((key) async {
          final row = await db.get('messages', key);
          if (row is! Map || row['id'] != key || !Db.retiredCopy(row)) return;
          final chat = row['chatId'];
          (retired[chat is String ? chat : ''] ??= <String>{}).add(key);
        }),
      );
    }
    for (final entry in retired.entries) {
      // Remove references first. If interrupted, the original is still there
      // to trigger the same cleanup next time. Never send a recall to peers.
      final remaining = (await db.msgs(entry.key))
        ..removeWhere((row) => entry.value.contains(row['id']));
      for (final row in remaining) {
        final reply = row['re'];
        if (reply is Map && entry.value.contains(reply['mid'])) {
          row.remove('re');
          await db.putMsg(row);
        }
      }
      final chat = chatOf(entry.key);
      if (chat != null) {
        _restoreMessagePreview(chat, remaining);
        await persistChat(chat);
      }
      for (final id in entry.value) {
        await db.delMsg(id);
      }
    }
    await db.put('kv', 'privacy77', true);
  }

  Future<void> init({
    void Function(Future<void> Function())? deferRestoredStart,
  }) async {
    if (_delivery.closed) {
      // The app reuses Core after a restore. The same contact may exist in
      // both profiles, so a previously loaded chat must not win over disk.
      _delivery = _DeliveryQueue();
      state.ready = false;
      state.profile = null;
      state.messages = {};
      state.typing = {};
      state.outbox.clear();
      state.neighbors = [];
      state.people = [];
      state.peopleQuery = '';
      state.peopleRefreshing = false;
      state.data['settings'] = RipploState.defaultSettings;
      loaded.clear();
      lastReset.clear();
      lastTyping.clear();
      seenIds.clear();
      _firstHops.clear();
      proofs.clear();
      helloCards.clear();
      askedAt.clear();
      greeted.clear();
      bridges.clear();
      byed.clear();
      searchText = '';
      peopleBase = null;
    }
    mobile = MobileFallback._(this, mobileFactory);
    rtc = SimplexCalls._(
      this,
      rtcFactory ??
          (mesh.isNative && Platform.isAndroid ? AndroidRtcLink.new : null),
    );
    internet = InternetRoutes(changed: _routesChanged);
    final vault = await createVault(mesh);
    state.insecureStorage = vault.insecure;
    state.devCrypto = mesh.devCrypto;
    own = await mesh.signalInit();
    _lastPreKeyCheck = now();
    dbOrNull = await openDb(dbName, vault, mesh, raw: raw);
    await groupCalls.prepare(vault);
    if (!vault.insecure) bluetoothReferences = BluetoothReferences(db);
    final settings = await db.get('kv', 'settings');
    if (settings is Map) {
      for (final e in settings.entries) {
        // Old installs and restored backups may have disabled the inbox.
        // Keep the compatibility default when loading these settings.
        if (e.key == 'backgroundRelay') continue;
        state.settings['${e.key}'] = e.value;
      }
      if (settings.containsKey('backgroundRelay') &&
          settings['backgroundRelay'] != true) {
        // Repair legacy settings before the next backup. A failed migration
        // must never block the inbox, and will be retried on the next launch.
        try {
          await db.put('kv', 'settings', {
            ...settings,
            'backgroundRelay': true,
          });
        } catch (error) {
          diagLog('Inbox preference migration deferred: ${error.runtimeType}');
        }
      }
    }
    // Older builds stored the default "on" even without a user choice.
    // Do not contact GitHub automatically until the user opts in.
    if (mobile.supported && state.settings['githubUpdateOptIn'] != true) {
      state.settings.autoUpdate = false;
    }
    if (mesh.isNative &&
        !mobile.supported &&
        settings is Map &&
        settings.containsKey('securityProfile')) {
      final prefs = state.settings;
      if (prefs.maximum) {
        // Keep the policy and its Tor configuration for a compatible build.
        // Persist the independent privacy choices even if the user later
        // explicitly selects Balanced. No relay consent is inferred.
        for (final k in [
          'privateAlerts',
          'hidden',
          'relayOnly',
          'directMesh',
        ]) {
          prefs[k] = true;
        }
        for (final k in [
          'readReceipts',
          'autoAttachments',
          'autoVideoPreview',
          'autoUpdate',
          'buzzAlerts',
          'publicRelays',
        ]) {
          prefs[k] = false;
        }
      } else {
        for (final k in [
          'securityProfile',
          'torSmp',
          'torOnion',
          'torBridges',
          'torSnowflake',
        ]) {
          prefs.remove(k);
        }
      }
      await db.put('kv', 'settings', {...prefs});
    }
    // Visibility is a short-lived grant. Never recover one from disk.
    if (mesh is MeshBridge) state.settings.hidden = true;
    state.contacts = {
      for (final (id, v) in await db.all('contacts'))
        id: {..._obj(v), 'verifyState': 'idle'},
    };
    // Purge obsolete carrier associations on upgrade and on every restore.
    // The local Messenger identity, history and verification remain intact.
    for (final id in state.contacts.keys.toList()) {
      final peer = contactOf(id);
      if (peer == null ||
          (!peer.containsKey('simNumber') &&
              !peer.containsKey('smsFallback'))) {
        continue;
      }
      peer.remove('simNumber');
      peer.remove('smsFallback');
      await persistContact(peer);
    }
    state.chats = [for (final (_, v) in await db.all('chats')) v];
    // Remove only the obsolete per-chat label, preserving archive and pin state.
    for (final chat in state.chats) {
      final platform = mesh;
      if (chat.vaultHidden && platform is MeshBridge) {
        fire(platform.dismissConversation(chat.id));
      }
      if (chat.containsKey('folder')) {
        chat.remove('folder');
        await persistChat(chat);
      }
    }
    await _retireCarrierCopies();
    state.chats.sort((a, b) => b.lastTs.compareTo(a.lastTs));
    // Independent reads can overlap Android channel round trips and vault
    // authentication. Keep the migration and outbox recovery ordered.
    final (p, tk, us, dl, un, pl, pr, profile) = await (
      db.get('kv', 'pending'),
      db.get('kv', 'tokens'),
      db.get('kv', 'unsent'),
      db.get('kv', 'devLogs'),
      db.get('kv', 'unsends'),
      db.get('kv', 'pendingLogs'),
      db.get('kv', 'peopleRefreshedAt'),
      db.get('kv', 'profile'),
    ).wait;
    pending = p is Map
        ? {for (final e in p.entries) '${e.key}': _obj(e.value)}
        : {};
    tokenPending = tk is Map && tk['pending'] is List
        ? [for (final x in tk['pending'] as List) '$x']
        : [];
    tokenUsed = tk is Map && tk['used'] is Map
        ? {
            for (final e in (tk['used'] as Map).entries)
              '${e.key}': '${e.value}',
          }
        : {};
    unsent = {
      if (us is List)
        for (final x in us) '$x',
    };
    state.devLogs = dl is List ? dl : const [];
    unsends = [
      if (un is List)
        for (final x in un) _obj(x),
    ];
    pendingLogs = [
      if (pl is List)
        for (final x in pl) _obj(x),
    ];
    state.peopleRefreshedAt = pr is num ? pr.toInt() : 0;
    state.needsOnboarding = profile == null;
    if (profile is Map) {
      loadMe(profile['name'] as String, (profile['avatar'] as String?) ?? '');
      await _resumeDeletes();
      await dropExpired();
      final restored = await db.get('kv', 'needsSessionReset') != null;
      if (deferRestoredStart != null && !restored) {
        throw StateError('Missing restore marker');
      }
      if (!restored) {
        await _repairPreviews();
        await _recoverUnlistedChats();
      }
      await recoverOutbox(reset: restored);
      if (restored) {
        await db.migrateFileChecks(
          state.chats.where((c) => c.type == 'direct').map((c) => c.id),
          restored: true,
        );
      }
      if (state.settings.maximum) await _pinTorOutbox();
      // Serialize local recovery with incoming chunks, without waiting for a peer.
      if (restored) {
        // Persist individual work before clearing the profile-wide marker.
        // A crash cannot silently leave a previously active channel enabled.
        for (final id in state.contacts.keys) {
          await db.put('kv', 'resetPeer/$id', true);
        }
        await _resetRestoredActions();
        await rtc._restore(true);
        await mobile._restore(true);
        await db.del('kv', 'needsSessionReset');
      }
      for (final key in await db.keysByPrefix('kv', 'resetPeer')) {
        final id = key.substring('resetPeer/'.length);
        if (contactOf(id) == null) {
          await db.del('kv', key);
        } else {
          _delivery.pendingResets.add(id);
        }
      }
      // Never start discovery, delivery, or relay synchronization before
      // local sessions are either renewed or blocked for a later retry.
      final renewed = await _retryRestoredSessions();
      if (deferRestoredStart != null) {
        // Finish validating and migrating the candidate without advertising
        // its identity, draining the local inbox or contacting any peer.
        for (final key in await db.keysByPrefix('relays', '')) {
          await db.del('relays', key);
        }
        deferRestoredStart(() async {
          await start();
          for (final peer in renewed) {
            _announceReset(peer);
          }
          state.ready = true;
          _resumeAuthority();
        });
        return;
      }
      // Read the veto before the first neighbour callback can wake the outbox.
      if (!restored && mobile.supported) {
        mobile._loadingRoutes = true;
        await mobile._loadAutomatic();
      }
      if (!restored) enqueue(_recoverTransfers);
      await start();
      if (!restored) {
        for (final id in state.contacts.keys.toList()) {
          final peer = contactOf(id);
          if (peer != null && peer.request == 'out') _expireInvite(peer);
          if (peer?['acceptUntil'] != null) _resumeAcceptance(peer!);
        }
      }
      for (final peer in renewed) {
        _announceReset(peer);
      }
      // Obsolete per-contact brokers are separate from the SimpleX pairings.
      for (final key in await db.keysByPrefix('relays', '')) {
        await db.del('relays', key);
      }
      if (!restored) {
        await rtc._restore(false);
        await mobile._restore(false);
        await xftp._restoreChecks();
        xftp._startMigration();
      }
    }
    state.ready = true;
    _resumeAuthority();
  }

  // A backup may predate a token redemption or a successful reply. Finish
  // all idempotent cleanup before clearing needsSessionReset, so a failed
  // write cannot turn the next startup into an ordinary retry of old actions.
  Future<void> _resetRestoredActions() async {
    if (tokenPending.isNotEmpty) {
      tokenPending.clear();
      await persistTokens();
    }
    for (final id in state.contacts.keys) {
      final peer = contactOf(id);
      if (peer == null || !peer.containsKey('acceptUntil')) continue;
      peer.remove('acceptUntil');
      // Keep the correlation ID for an unanswered incoming invitation.
      if (peer.request != 'in') peer.remove('replyInviteId');
      await persistContact(peer);
    }
    for (final chat in state.chats) {
      var changed = false;
      if (chat.type == 'group' && !chat.excluded && chat['owner'] is String) {
        chat['recoverAuthority'] = true;
        changed = true;
        for (final key in [
          'handoff',
          'lastHandoff',
          'pendingMod',
          'requestMod',
          'modLog',
          'modRefused',
        ]) {
          chat.remove(key);
        }
      }
      for (final key in const [
        'pendingReads',
        'pendingRoster',
        'rosterPacket',
      ]) {
        if (!chat.containsKey(key)) continue;
        chat.remove(key);
        changed = true;
      }
      if (changed) await persistChat(chat);
    }
  }

  // Compare only durable reactions. A later tap may still be writing to the
  // vault and must not cancel the user's previous choice if that write fails.
  Future<void> _compactPendingReactions(Iterable<Msg> committed) async {
    (String, String)? key(Msg m) {
      if (m['reaction'] is! int ||
          m.from != 'me' ||
          m.unsent ||
          m.att != null) {
        return null;
      }
      final target = m.re?['mid'];
      return target is String && target.isNotEmpty ? (m.chatId, target) : null;
    }

    final latest = <(String, String), int>{};
    for (final m in committed) {
      final k = key(m);
      if (k == null) continue;
      final seq = m['reaction'] as int;
      if (seq > (latest[k] ?? 0)) latest[k] = seq;
    }
    if (latest.isEmpty) return;

    // Invalidate all in-flight retries before awaiting any deletion. Group
    // replacements (including withdrawals) have their own full recipient list.
    final obsolete = <String, Set<String>>{};
    for (final m in state.outbox.values) {
      final seq = latest[key(m)];
      if (seq == null || (m['reaction'] as int) >= seq) continue;
      m.unsent = true;
      (obsolete[m.chatId] ??= {}).add(m.id);
    }
    for (final entry in obsolete.entries) {
      for (final id in entry.value) {
        state.outbox.remove(id);
      }
      state.msgs(entry.key)?.removeWhere((m) => entry.value.contains(m.id));
    }
    // delMsg is ordered after any outstanding writes for the same id.
    await Future.wait(obsolete.values.expand((ids) => ids).map(db.delMsg));
  }

  // Recover before neighbor callbacks, without loading every chat or blob.
  // Never send messages automatically from a restored backup.
  Future<void> recoverOutbox({bool reset = false}) async {
    final pendingRows = await db.pendingMessages(reset: reset);
    state.outbox.clear();
    for (final row in pendingRows) {
      final id = row['chatId'] as String;
      if (chatOf(id) == null) continue;
      final rows = state.msgs(id);
      final current = rows?.where((m) => m.id == row['id']).firstOrNull;
      if (current != null) {
        if (Db.isPendingMessage(current)) state.outbox[current.id] = current;
        continue;
      }
      if (rows == null) state.messages[id] = state.list<Msg>();
      row['status'] = 'out_of_range';
      final m = Msg(state.map(row));
      state.msgs(id)!.add(m);
      state.outbox[m.id] = m;
    }
    // Covers upgrades and interruption between storing a replacement and
    // dropping the previous pending choice. Restored backups stay manual.
    await _compactPendingReactions(state.outbox.values);
    for (final path in await db.keysByPrefix('transfers', 'send')) {
      if (!state.outbox.containsKey(path.substring(5))) {
        await db.del('transfers', path);
      }
    }
  }

  Timer? _visibilityTimer;
  final _visibilityClock = Stopwatch();
  int get visibilitySecondsLeft => _visibilityTimer?.isActive == true
      ? max(0, 600 - _visibilityClock.elapsed.inSeconds)
      : 0;

  Future<void> _startTransport() async {
    final native = mesh;
    final prefs = state.settings;
    if (native is MeshBridge) {
      await native.startPrivate(
        me.tag,
        true, // Keep Android reception active when the UI is hidden.
        prefs.nearbyOff,
        prefs.directMesh,
      );
    } else {
      await mesh.start(me.tag);
    }
  }

  Future<void> start() async {
    if (mesh.isNative && Platform.isAndroid) {
      unsubs.add(AndroidCallCamera.listen((data) => calls.onMedia(data, null)));
    }
    unsubs.add(
      mesh.on(
        'packet',
        (e) => onPacket(
          e['packet'] as Uint8List,
          e['from'] as String?,
          e['rawReceipt'] as String?,
        ),
      ),
    );
    unsubs.add(mesh.on('neighbor', onNeighbor));
    unsubs.add(
      mesh.on('networkRoute', (event) {
        final previous = internet.generation;
        internet.networkChanged(event);
        if (previous != internet.generation) {
          mobile._network();
        }
      }),
    );
    unsubs.add(mesh.on('relayIdleExit', (_) => mobile._idleExit()));
    unsubs.add(
      mesh.on('relayVisibility', (event) {
        mobile._visibility(event);
        if (event['background'] == false) {
          _reviewLocalOutbox();
          final pending = _pausedInbox.values.toList();
          _pausedInbox.clear();
          for (final resume in pending) {
            enqueue(resume);
          }
        }
        if (event['background'] == true) groupCalls._refreshNotice();
      }),
    );
    if (calls.relayAlert != null) {
      unsubs.add(
        mesh.on('relayDecline', (e) => calls.declineRelay(e['peer'], e['id'])),
      );
    }
    unsubs.add(
      mesh.on('radioOnly', (e) {
        internet.restrictToRadio(e['enabled'] == true);
        if (internet.radioOnly) {
          rtc._cancel();
        }
        mobile._network();
      }),
    );
    unsubs.add(mesh.on('loraReach', (e) => onLoraReach('${e['dest']}')));
    unsubs.add(mesh.on('opened', (rec) => enqueue(() => handleOpened(rec))));
    if (relayAdapter != null) {
      state.removeListener(_scheduleRelays);
      state.addListener(_scheduleRelays);
      _scheduleRelays();
    }
    await _startTransport();
    fire(mesh.setHello(b64(me.card), state.settings.hidden));
    for (final n in await mesh.getNeighbors()) {
      onNeighbor({...n, 'up': true});
    }
    for (final item in await mesh.drainInbox()) {
      switch (item) {
        case InboxOpened(:final opened):
          enqueue(() => handleOpened(opened));
        case InboxPacket(:final packet, :final from, :final rawReceipt):
          onPacket(packet, from, rawReceipt);
      }
    }
    fire(flushUnsends());
    logTimer?.cancel();
    logTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      if (relayAdapter != null) {
        if (_relayMembers.length !=
            (_buses.firstOrNull?.contacts.length ?? 0)) {
          _stopRelays();
        }
        _scheduleRelays();
      }
      _reviewLocalOutbox();
      _resumeModeration();
      fire(flushPendingLogs());
      fire(_refreshCard());
      if (_delivery.pendingResets.isNotEmpty) {
        fire(
          _retryRestoredSessions().then<void>((contacts) {
            for (final peer in contacts) {
              _announceReset(peer);
            }
          }),
        );
      }
      if (state.settings.readReceipts) {
        for (final chat in state.chats) {
          if (chat['pendingReads'] != null) _wakeReads(chat.id);
        }
      }
    });
    fire(flushPendingLogs());
  }

  Future<void> close() async {
    state.removeListener(_scheduleRelays);
    _stopRelays();
    _stopPeers();
    for (final timer in _inboxRetries.values) {
      timer.cancel();
    }
    _inboxRetries.clear();
    for (final timer in _chatRepairs.values) {
      timer.cancel();
    }
    _chatRepairs.clear();
    _deleteRetry?.cancel();
    _deleteRetry = null;
    _receiptWrites.clear();
    _pausedInbox.clear();
    groupCalls.close();
    calls.hangup();
    _visibilityTimer?.cancel();
    for (final timer in _acceptTimers.values) {
      timer.cancel();
    }
    _acceptTimers.clear();
    _inviteJobs.clear();
    _delivery.close();
    xftp._close();
    documents.cancel(remote: true);
    internet.close();
    await mobile._close();
    logTimer?.cancel();
    logTimer = null;
    for (final u in unsubs) {
      u();
    }
    unsubs = [];
    for (final id in waits.keys.toList()) {
      settle(id, txFail);
    }
    for (final tt in typingTimers.values) {
      tt.cancel();
    }
    typingTimers.clear();
    state.livePositions.clear();
    await xftp._migration;
    await dbOrNull?.close();
  }

  final _neighborSamples = Expando<Object>();

  void onNeighbor(Map<String, Object?> e) {
    final node = e['node'] as String;
    final up = e['up'] == true;
    final medium = e['medium'], kbps = e['kbps'], rttMs = e['rttMs'];
    diagLog(
      'neighbor ${up ? 'up ' : 'down '}[local] $medium ${kbps}kbps',
    );
    final i = state.neighbors.indexWhere((n) => n.node == node);
    final previous = i >= 0 ? state.neighbors[i] : null;
    final changed = previous != null && previous.medium != medium;
    if (!up) {
      if (i >= 0) state.neighbors.removeAt(i);
      groupCalls._lostHop(node);
      _releaseHop(node);
      if (previous?.lora == true) _releaseHop('radio');
      _considerRadio();
      helloCards.remove(node);
      greeted.remove(node);
      bridges.remove(node);
      askedAt.remove(node);
      byed.remove(node);
      return;
    }
    final lora = medium == 'lora';
    if (lora) bridges.add(node);
    if (i >= 0) {
      final n = state.neighbors[i];
      n['medium'] = medium;
      if (changed) {
        n.remove('links');
        _releaseHop(node);
        final card = n['card'];
        final id = card is Map ? card['id'] : null;
        if (id is String && !lora) resendFor(id);
      }
      if (lora) {
        n['lora'] = true;
        n['name'] = e['name'] as String? ?? '';
      }
      n['kbps'] = kbps;
      if (changed || rttMs is num) n['rttMs'] = rttMs;
      if (!truthy(n['card']) &&
          !bridges.contains(node) &&
          now() - (askedAt[node] ?? 0) > 5000) {
        sendHello(node, true);
      }
    } else {
      state.neighbors.add(
        Neighbor(
          state.map({
            'node': node,
            'medium': medium,
            'kbps': kbps,
            'rttMs': rttMs,
            if (bridges.contains(node)) 'bridge': true,
            if (lora) 'lora': true,
            if (lora) 'name': e['name'] as String? ?? '',
          }),
        ),
      );
      if (lora) _considerRadio();
      askCard(node, 0);
      fire(flushUnsends());
      fire(flushPendingLogs());
    }
    final snapshot = state.neighbors.firstWhere((n) => n.node == node);
    final sample = Object();
    _neighborSamples[snapshot] = sample;
    fire(
      mesh.getNeighbors().then<void>((all) {
        Map<String, Object?>? fresh;
        for (final x in all) {
          if (x['node'] == node) fresh = x;
          if (fresh != null) break;
        }
        final cur = state.neighbors.where((n) => n.node == node).firstOrNull;
        if (fresh?['links'] != null &&
            cur != null &&
            identical(cur, snapshot) &&
            identical(_neighborSamples[cur], sample) &&
            cur.medium == medium &&
            fresh?['medium'] == medium) {
          cur['links'] = fresh!['links'];
          if (fresh['kbps'] is num) cur['kbps'] = fresh['kbps'];
          if (fresh['rttMs'] is num) cur['rttMs'] = fresh['rttMs'];
          if (fresh['name'] is String) cur['name'] = fresh['name'];
        }
      }),
    );
    final nb = state.neighbors.firstWhere((n) => n.node == node);
    if (nb['card'] == null && helloCards.containsKey(node)) {
      nb['card'] = helloCards[node];
      // Some transports deliver a hello before the neighbor-up callback.
      final id = helloCards[node]?['id'];
      if (id is String && !nb.bridge) resendFor(id);
    }
    if (!lora) _resumeRadioAttempts();
    if ((i < 0 || changed) && !nb.bridge && nb['card'] == null) {
      // A returning known node can be available before its new hello card.
      final missing = <String>{
        for (final m in state.outbox.values)
          if ((m.att != null || _directDelivery) &&
              m.waiting &&
              !m.unsent &&
              !m.retryPaused)
            ...(m.undelivered ?? const []).whereType<String>(),
      };
      for (final id in missing) {
        if (_localLink(id)?.node == node) resendFor(id);
      }
    }
    if (i < 0 && !lora) sendHello(node, nb['card'] == null);
  }

  bool isLoraNode(String? node) =>
      node != null && state.neighbors.any((n) => n.node == node && n.lora);

  void onLoraReach(String tag) {
    for (final v in state.contacts.values) {
      final c = Contact(v as ObsMap);
      if (truthy(c.ik) && hex(tagOf(c)) == tag) {
        c['loraAt'] = now();
        if (!truthy(c.request) && c.cardAck) {
          resendFor(c.id, radio: !_reachable(c.id));
        }
        return;
      }
    }
  }

  // The token is local bridge metadata, never read from wire payloads.
  void _leasedPacket(
    Packet packet,
    String? from,
    String receipt,
    MeshBridge bridge,
  ) {
    final id = hex(packet.id);
    enqueue(() async {
      final previous = fromLora;
      try {
        if (!seenIds.contains(id)) {
          fromLora = isLoraNode(from);
          if (packet.payload.first == _transferTag) {
            if (!fromLora) await _onTransfer(packet.payload);
          } else {
            await onSealed(packet.payload, durable: true);
          }
          seenIds.add(id);
          if (seenIds.length > 2000) seenIds.remove(seenIds.first);
        }
        await bridge.confirmInbox(receipt);
      } catch (_) {
        await bridge.releaseInbox(receipt);
        rethrow;
      } finally {
        fromLora = previous;
      }
    });
  }

  void onPacket(Uint8List bytes, String? from, [String? rawReceipt]) {
    Packet p;
    try {
      p = decodePacket(bytes);
    } catch (_) {
      return;
    }
    final id = hex(p.id);
    switch (p.type) {
      case PacketType.data:
        final bridge = mesh;
        if (rawReceipt != null && bridge is MeshBridge) {
          _leasedPacket(p, from, rawReceipt, bridge);
          return;
        }
        if (seenIds.contains(id)) return;
        seenIds.add(id);
        if (seenIds.length > 2000) seenIds.remove(seenIds.first);
        if (p.payload.isEmpty) return;
        if (p.payload[0] == _transferTag) {
          if (!isLoraNode(from)) enqueue(() => _onTransfer(p.payload));
        } else if (p.payload[0] == 2) {
          enqueue(() => onChunk(p));
        } else if (p.payload[0] == 1 ||
            (mesh.devCrypto && p.payload[0] == 0xee)) {
          final lora = isLoraNode(from);
          enqueue(() async {
            fromLora = lora;
            try {
              await onSealed(p.payload);
            } finally {
              fromLora = false;
            }
          });
        }
      case PacketType.ack:
        settle(hex(p.dest), (ok: true, hops: p.hops, error: false));
      case PacketType.deadEnd:
        final d = discover;
        if (d != null && hex(p.dest) == d.id) {
          d.settle();
        } else {
          settle(hex(p.dest), txFail);
        }
      case PacketType.discover:
        onDiscover(p);
      case PacketType.reply:
        onReply(p);
      case PacketType.app:
        if (from != null) fire(onApp(p, from));
    }
  }

  // Pin the first hop to the known recipient. No flood, bridge or LoRa
  // fallback. The destination itself still sees its normal routing tag.
  String? _privateHop(Uint8List pkt) {
    final dest = hex(decodePacket(pkt).dest);
    for (final id in state.contacts.keys) {
      final peer = contactOf(id);
      if (peer == null ||
          peer.conflict ||
          !truthy(peer.ik) ||
          truthy(peer.request) ||
          hex(tagOf(peer)) != dest) {
        continue;
      }
      final n = neighborOf(id, null);
      if (n != null && !n.bridge && !n.lora && !bridges.contains(n.node)) {
        return n.node;
      }
    }
    return null;
  }

  Future<TxResult> transmit(
    Uint8List pkt, [
    int? ms,
    String? via,
    void Function()? onAckTimeout,
  ]) {
    if (_suspendTraffic || state.settings.nearbyOff || state.settings.maximum) {
      return Future.value(txFail);
    }
    if (state.settings.directMesh && pkt[1] == PacketType.data) {
      final hop = _privateHop(pkt);
      if (hop == null || via == 'radio') return Future.value(txFail);
      if (via != 'localWifi/$hop' && via != 'bluetooth/$hop') via = hop;
      if (mesh is! RoutedMesh) return Future.value(txFail);
    }
    final id = pktId(pkt);
    final done = Completer<TxResult>();
    final timer = Timer(Duration(milliseconds: ms ?? tm('ack')), () {
      settle(id, txFail);
      onAckTimeout?.call();
    });
    waits[id] = (done: done, timer: timer);
    if (via != null) _firstHops[id] = via.split('/').last;
    final transport = mesh;
    Future.sync(
      () => via != null && transport is RoutedMesh
          ? (transport as RoutedMesh).sendVia(pkt, via)
          : mesh.send(pkt),
    ).then<void>((count) {
      // The native route can disappear between encryption and queueing.
      if (count == 0) settle(id, txFail);
    }, onError: (Object _) => settle(id, txError));
    return done.future;
  }

  void settle(String id, TxResult result) {
    _firstHops.remove(id);
    final w = waits.remove(id);
    if (w == null) return;
    w.timer.cancel();
    w.done.complete(result);
  }

  Future<Uint8List> buildPacket(
    Contact c,
    Map<String, Object?> extra, [
    bool bare = false,
  ]) async {
    var obj = extra;
    if (!bare) {
      if (!c.cardAck) {
        obj = {
          ...extra,
          'c': b64(me.card),
          if (truthy(c['token'])) 'tk': c['token'],
        };
        if (!truthy(c['cardSent'])) {
          c['cardSent'] = now();
          fire(persistContact(c));
        }
      }
      if ((truthy(me.avatar) || truthy(c['avSent'])) &&
          c['avSent'] != me.avVer) {
        obj = {...obj, 'av': me.avatar};
        c['avSent'] = me.avVer;
        fire(persistContact(c));
      }
      if (c['nameSent'] != me.name) {
        obj = {...obj, 'nm': me.name};
        c['nameSent'] = me.name;
        fire(persistContact(c));
      }
      if (c['verification'] != 'none' && c['vfSent'] != c['verification']) {
        obj = {...obj, 'vf': c['verification']};
        c['vfSent'] = c['verification'];
        fire(persistContact(c));
      }
    }
    // A small encrypted capability only. Never delay sending for a key exchange.
    if (const {'msg', 'smpReceipt', 'smpRoute'}.contains(extra['t']) &&
        _canUpgrade(c)) {
      obj = {...obj, 'pq1': true};
    }
    // Refresh a rotated recovery card inside an authenticated message.
    // Avoid large packets on radio paths and repeated uploads on retries.
    if (_signalKeys != null &&
        extra['t'] == 'msg' &&
        !internet.radioOnly &&
        !truthy(c.request) &&
        extra['text'] is String) {
      final revision = ByteData.sublistView(own.bundle).getUint32(38);
      if (revision > 1 &&
          c['keyAck'] != revision &&
          (extra['text'] as String).length <= 1200 &&
          (c['keySent'] != revision ||
              now() - (c['keySentAt'] as int? ?? 0) >= 86400000)) {
        obj = {...obj, 'c': b64(me.card)};
        c['keySent'] = revision;
        c['keySentAt'] = now();
        fire(persistContact(c));
      }
      if (c['keyStored'] case final int seen) obj = {...obj, 'kr': seen};
    }
    if (!bare &&
        const {
          'invite',
          'accept',
          'profile',
          'group',
          'msg',
        }.contains(extra['t'])) {
      obj = {...obj, 'savedV1': true};
    }
    final payload = await _sealFor(c, utf8(jsonEncode(obj)));
    return encodePacket(
      type: PacketType.data,
      dest: tagOf(c),
      payload: payload,
    );
  }

  // Keep the call button and the actual transport on the same readiness
  // checks, including during Android's Wi-Fi to cellular handover.
  CallAccess? callAccess(String id) {
    final peer = contactOf(id);
    // Waiting for Tor or an authenticated invitation is allowed here.
    // _startCall still requires canCall and the per-call consent gate.
    if (_delivery.closed || _suspendTraffic || peer == null ||
        !consented(peer) || peer.conflict ||
        internet.radioOnly ||
        internet.path == InternetPath.none) {
      return null;
    }
    final simplex = !rtc.supported || state.insecureStorage
        ? SimplexCallStatus.unsupported
        : !mobile.paired(id)
        ? SimplexCallStatus.unpaired
        : rtc.options(id) == null
        ? SimplexCallStatus.disabled
        : rtc.available(id)
        ? SimplexCallStatus.ready
        : mobile.offline
        ? SimplexCallStatus.validating
        : mobile.contactFailed(id)
        ? SimplexCallStatus.failed
        : SimplexCallStatus.connecting;
    final local = !state.settings.maximum && simplex != SimplexCallStatus.ready &&
        calls.hasNeighbor(id, null);
    final recoverable = !local && !mobile.offline && !rtc.owns(id) &&
        rtc.options(id) != null && mobile._known(id) &&
        (mobile.paired(id) || mobile.canBootstrap(id) ||
            mobile.canRefreshNearby(id) || mobile._verifiedForRepair(id) ||
            (state.settings.maximum && !mobile.torReady));
    return CallAccess(
      simplex,
      local: local,
      privateReady: rtc.available(id) && !mobile.available(id),
      recover: recoverable && simplex != SimplexCallStatus.ready
          ? () => fire(mobile.prepareCallRoute(id, tapped: true)) : null,
      hint: !local && rtc.supported && mobile._known(id) &&
          (simplex == SimplexCallStatus.unpaired || simplex == SimplexCallStatus.disabled)
          ? (simplex == SimplexCallStatus.disabled &&
              state.settings['relayOnly'] != true ? 'rtcOff' : rtc.connectionHint(id))
          : null,
    );
  }

  // Shared by chat and history. The caller owns cancellation and navigation.
  Future<bool> awaitCallRoute(String id, CallAccess initial,
      bool Function() current) async {
    final peer = contactOf(id);
    final identity = peer?.ik;
    final profile = state.settings.profile;
    bool valid() => current() && identical(peer, contactOf(id)) &&
        peer?.ik == identity && peer?.conflict == false &&
        state.settings.profile == profile && state.call == null && !state.lockedCall;
    if (!valid()) return false;
    calls.lastStage = 'routing';
    calls.retries = 0;
    final live = dbOrNull != null;
    if (live) rtc._routingReport(id, 'routing');
    // Keep a cancellable foreground attempt alive across Tor bootstrap
    // and a full reconnect cycle. Never dial later after leaving the view.
    // Never extend a pending dial for an unpaired contact. Only an
    // already associated peer can wait for a cold Tor circuit.
    final limit = live && mobile.enabled && mobile.paired(id) &&
        initial.simplex != SimplexCallStatus.unpaired && !mobile.torReady
        ? 400 : 100;
    var recovering = initial.recover != null;
    initial.recover?.call();
    for (var i = 0; i < limit; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 150));
      if (!valid()) return false;
      final access = callAccess(id);
      if (access == null) break;
      if (access.ready) return true;
      if (live && (!mobile.enabled || !mobile.selected(id) ||
          mobile.unsupportedBridge || mobile._syncError == 'consent' ||
          mobile.blockedFor(id) || access.simplex == SimplexCallStatus.disabled)) {
        break;
      }
      if (live && i % 20 == 19 && !mobile.offline) fire(mobile.sync());
      if (!recovering && access.recover != null) {
        recovering = true;
        access.recover!();
      }
    }
    if (valid()) {
      calls.lastStage = 'noRoute';
      if (live) rtc._routingReport(id, 'noRoute');
    }
    return false;
  }

  Future<void> startCall(String id) => _startCall(id, false);

  Future<void> startVideoCall(String id) => _startCall(id, true);

  Future<void> _startCall(String id, bool video) async {
    if (!canCall(contactOf(id))) throw RipploError('call_no_contact');
    if (groupCalls.busy) throw RipploError('call_busy');
    if (state.call != null && state.call?.status != 'ended') {
      throw RipploError('call_busy');
    }
    final test = rtc._consumeTest();
    final ready = rtc.available(id);
    // Retain genuine nearby/offline calls in Performance and Balanced. A ready internet
    // session uses only the anonymous path; Maximum may never use LAN.
    final protected = privateOnlineCalls && (ready || state.settings.maximum);
    if ((test || protected) && !ready) throw RipploError('call_no_link');
    return calls.start(id, video: video, torTest: test || protected);
  }

  bool _canAnswerLocked(String peer) =>
      !state.settings.maximum && !state.settings.relayOnly &&
      !state.settings.appLock && !state.hidesChat(peer) &&
      contactOf(peer)?.identityVerified == true;

  final _answering = <String>{};

  Future<void> acceptCall() async {
    final id = state.call?.id;
    if (id == null || state.call?.dir != 'in' || !_answering.add(id)) return;
    try {
      await _acceptOnce();
    } finally {
      _answering.remove(id);
    }
  }

  Future<void> _acceptOnce() async {
    final current = state.call;
    final s = rtc._session;
    if (current == null || current.status != 'ringing') return;
    if (s != null && !s.caller && s.id == current.id) {
      final granted = state.lockedCall
          ? _canAnswerLocked(s.peer) && current.dir == 'in' &&
              current.peer == s.peer && current['relayOffer'] == true &&
              !_suspendTraffic && !_delivery.closed &&
              rtc.allowed(s.peer) && rtc.options(s.peer)?.direct == true
          : s.torTest && !legacyRouteAdapters
              // An authenticated Tor-only offer never needs permission to
              // expose the IP address, including in Performance. Accepting
              // the call still requires the user's ordinary answer action.
              ? rtc._anonymousCapable && !_suspendTraffic &&
                  !_delivery.closed && rtc.allowed(s.peer)
              : await rtc._approve([s.peer]);
      if (!identical(s, rtc._session) ||
          state.call?.id != s.id ||
          state.call?.status != 'ringing') {
        return;
      }
      if (!granted) {
        calls.hangup();
        return;
      }
      rtc._consent(s);
    }
    await calls.accept();
  }

  void hangUp() => calls.hangup();

  void setMuted(bool muted) => calls.setMuted(muted);

  void tellVerified(Contact c) {
    if (!consented(c)) return;
    void failed() => c.vfSent = '?';
    fire(
      buildPacket(c, {'t': 'profile'})
          .then((p) => transmit(p))
          .then<void>((r) {
            if (!r.ok) failed();
          })
          .catchError((Object _) => failed()),
    );
  }

  String newInviteLink() {
    final raw = random(8);
    tokenPending.add(b64url(raw));
    if (tokenPending.length > maxTokens) tokenPending.removeAt(0);
    fire(persistTokens());
    return encodeLink(me.card, raw);
  }

  String myInviteLink() => newInviteLink();

  Future<void> redeem(String f, String tk) async {
    final i = tokenPending.indexOf(tk);
    if (i >= 0) {
      tokenPending.removeAt(i);
      tokenUsed[tk] = f;
      if (tokenUsed.length > maxUsed) tokenUsed.remove(tokenUsed.keys.first);
      await persistTokens();
    } else if (tokenUsed[tk] != f) {
      return;
    }
    final c = contactOf(f);
    if (c != null && !truthy(c.request) && c.addedVia == 'incoming') {
      c['addedVia'] = 'link';
      await persistContact(c);
    }
  }

  Future<void> createProfile(String name) async {
    final clean = cleanName(name);
    if (clean.isEmpty) throw RipploError('bad_name');
    if (mobile.supported && state.needsOnboarding && !state.settings.maximum &&
        !state.settings.containsKey('readReceipts') &&
        await db.get('kv', 'profile') == null) {
      await saveSettings({'readReceipts': true});
    }
    await db.put('kv', 'profile', {'name': clean});
    loadMe(clean);
    state.needsOnboarding = false;
    if (mobile.supported) await mobile._loadAutomatic();
    await start();
    if (mobile._maintain) mobile._watch();
  }

  void pushProfile() {
    for (final n in state.neighbors.toList()) {
      sendHello(n.node, false);
    }
    for (final id in state.contacts.keys.toList()) {
      final c = contactOf(id);
      if (c == null || !consented(c)) continue;
      void failed() {
        c.avSent = '?';
        c.nameSent = '?';
        c.vfSent = '?';
      }

      fire(
        buildPacket(c, {'t': 'profile'})
            .then((p) => transmit(p))
            .then<void>((r) {
              if (!r.ok) failed();
            })
            .catchError((Object _) => failed()),
      );
    }
  }

  Future<void> setAvatar(String? avatar) async {
    if (truthy(avatar) && !isAvatar(avatar)) throw RipploError('bad_avatar');
    loadMe(me.name, avatar ?? '');
    await db.put('kv', 'profile', {'name': me.name, 'avatar': me.avatar});
    pushProfile();
  }

  Future<void> setName(String name) async {
    final clean = cleanName(name);
    if (clean.isEmpty) throw RipploError('bad_name');
    if (clean == me.name) return;
    loadMe(clean, me.avatar);
    await db.put('kv', 'profile', {'name': me.name, 'avatar': me.avatar});
    pushProfile();
  }

  void sendHello(String node, bool ask) {
    if (state.settings.hidden) {
      final nb = state.neighbors.where((n) => n.node == node).firstOrNull;
      final card = nb == null || !truthy(nb['card'])
          ? helloCards[node]
          : nb['card'];
      final id = card is Map ? card['id'] : null;
      final c = id is String ? contactOf(id) : null;
      if (!truthy(id) || c == null || truthy(c.request)) return;
    }
    greeted.add(node);
    if (ask) askedAt[node] = now();
    diagLog('hello out [local]${ask ? ' ask' : ''}');
    fire(
      mesh.sendApp(
        node,
        utf8(jsonEncode({'t': 'hello', 'card': b64(me.card), if (ask) 'r': 1})),
      ),
    );
  }

  void askCard(String node, int n) {
    final ms = n >= 20 ? 60000 : min(tm('helloRetry') * (1 << n), 60000);
    later(ms, () {
      final nb = state.neighbors.where((x) => x.node == node).firstOrNull;
      if (nb == null ||
          truthy(nb['card']) ||
          bridges.contains(node) ||
          byed.contains(node)) {
        return;
      }
      sendHello(node, true);
      askCard(node, n + 1);
    });
  }

  Future<Uint8List> _sealFor(Contact c, Uint8List body) async {
    final session = _delivery;
    final work = session.repairing[c.id];
    if (work != null || session.pendingResets.contains(c.id)) {
      if (!await (work ?? _renewSession(c))) throw RipploError('no_session');
    }
    if (session.closed || !identical(session, _delivery)) {
      throw RipploError('no_session');
    }
    if (c.conflict) throw RipploError('conflict');
    return mesh.signalSeal(hex(tagOf(c)), body);
  }

  Future<List<Contact>> _retryRestoredSessions() async {
    final session = _delivery;
    final done = <Contact>[];
    for (final id in session.pendingResets.toList()) {
      if (session.closed) break;
      final c = contactOf(id);
      if (c != null && await _renewSession(c)) done.add(c);
    }
    return done;
  }

  Future<bool> _renewSession(Contact c) {
    final session = _delivery;
    final id = c.id;
    return session.repairing.putIfAbsent(
      id,
      () => Future<bool>.microtask(() async {
        bool current() =>
            !session.closed &&
            identical(session, _delivery) &&
            identical(contactOf(id), c);
        try {
          if (!current() || !truthy(c.ik)) return false;
          final tag = hex(tagOf(c));
          final card = truthy(c.card) ? checkCard(unb64(c.card!)) : null;
          if (card != null && (card.id != id || b64(card.ik) != c.ik)) {
            return false;
          }
          await mesh.signalForget(tag);
          if (!current()) return false;
          if (card != null) {
            final created = await mesh.signalAddContact(card.bundle);
            if (!current() || created != tag) return false;
          }
          // A contact with no invitation card has no usable session after
          // forget. It must establish one via a fresh authenticated message.
          if (session.pendingResets.contains(id)) {
            await db.del('kv', 'resetPeer/$id');
            session.pendingResets.remove(id);
          }
          if (card == null || !current()) return false;
          lastReset[id] = now();
          return true;
        } catch (_) {
          // The per-contact marker stays on disk. A failure for one contact
          // must not prevent the rest of the profile from opening.
          return false;
        } finally {
          session.repairing.remove(id);
        }
      }),
    );
  }

  void _announceReset(Contact c) {
    if (_delivery.closed ||
        !identical(contactOf(c.id), c) ||
        truthy(c.request) ||
        c.conflict) {
      return;
    }
    final session = _delivery;
    fire(
      buildPacket(c, {'t': 'reset'}).then<void>((packet) async {
        if (!session.closed && identical(contactOf(c.id), c)) {
          await transmit(packet);
        }
      }),
    );
  }

  Future<bool> resetSession(Contact c) async {
    if (!truthy(c.card) ||
        _delivery.repairing.containsKey(c.id) ||
        now() - (lastReset[c.id] ?? 0) < resetGap) {
      return false;
    }
    lastReset[c.id] = now();
    if (!await _renewSession(c)) return false;
    _announceReset(c);
    return true;
  }

  Future<Map<String, Object?>> restoreBackup(String code) async {
    final r = await mesh.backupRestore(code);
    // Android installs the marker atomically with the restored rows.
    if (!Platform.isAndroid || !mesh.isNative) {
      final d = await openDb(dbName, await createVault(mesh), mesh, raw: raw);
      try {
        await d.put('kv', 'needsSessionReset', {'at': now()});
      } finally {
        await d.close();
      }
    }
    return r;
  }

  Future<void> deleteChat(String chatId) {
    final result = queue.then((_) => _deleteChat(chatId));
    queue = result.catchError((Object error) {
      diagLog('chat deletion failed ${error.runtimeType}');
    });
    return result;
  }

  // Local-only evidence of a previously committed text. Wire IDs are
  // already sender-scoped. Do not retain content or expose IDs in KV keys.
  String _deletedTextKey(String local) =>
      'smpFallback/deletedText/${c.sha256.convert(utf8('${me.id}/$local'))}';

  // Exact digests in encrypted buckets, never a probabilistic filter.
  // Legacy individual markers remain readable during incremental conversion.
  String _bucket(String key) =>
      'smpFallback/deletedText/b-${key.split('/').last[0]}';
  Future<bool> _deletedText(String local) async {
    final key = _deletedTextKey(local);
    if (await db.has('kv', key)) return true;
    final entries = await db.get('kv', _bucket(key));
    return entries is List && entries.contains(key.split('/').last);
  }

  Future<void> _compactMarkers() async {
    const prefix = 'smpFallback/deletedText';
    final batches = <String, List<String>>{};
    for (final key in await db.keysByPrefix('kv', prefix)) {
      if (!RegExp(r'^smpFallback/deletedText/[a-f0-9]{64}$').hasMatch(key)) {
        continue;
      }
      (batches[_bucket(key)] ??= []).add(key);
    }
    for (final entry in batches.entries) {
      final old = await db.get('kv', entry.key);
      if (old != null && old is! List) throw const FormatException();
      final merged = <String>{
        if (old is List) ...old.cast<String>(),
        for (final key in entry.value) key.split('/').last,
      };
      await db.put('kv', entry.key, merged.toList());
      final saved = await db.get('kv', entry.key);
      if (saved is! List || !saved.toSet().containsAll(merged)) {
        throw StateError('incomplete marker bucket');
      }
      for (final key in entry.value) {
        await db.del('kv', key);
      }
    }
  }

  String get _deletePrefix => 'smpFallback/${me.id}/deleting';

  Timer? _deleteRetry;
  Future<void> _resumeDeletes([int attempt = 0]) async {
    var deferred = false;
    for (final key in await db.keysByPrefix('kv', _deletePrefix)) {
      final plan = await db.get('kv', key);
      if (plan is! Map || plan['chat'] is! String || plan['ids'] is! List) {
        continue;
      }
      final chat = plan['chat'] as String;
      if (key != '$_deletePrefix/$chat') continue;
      final ids = (plan['ids'] as List).cast<String>().toSet();
      // Legacy plans never recorded inbox membership. Do not infer it
      // from today's journal, which may contain later messages.
      final inbox = plan['inbox'] as List? ?? const [];
      for (var pass = 0; pass < 2; pass++) {
        try {
          await _finishDelete(chat, ids, inbox);
          db.deleting.removeAll(ids);
          break;
        } catch (error) {
          diagLog('pending delete ${error.runtimeType}');
          if (pass == 0) continue;
          deferred = true;
          db.hideDeleting(ids);
          state.msgs(chat)?.removeWhere((m) => ids.contains(m.id));
          for (final id in ids) {
            state.outbox.remove(id);
          }
          // Retrying an old plan must not erase a later arrival or its badge.
          final current = chatOf(chat);
          if (current != null) {
            try {
              final remaining = await db.msgs(chat);
              if (remaining.isEmpty) {
                state.chats = state.chats.where((c) => c.id != chat).toList();
              } else {
                _restoreMessagePreview(current, remaining);
              }
            } catch (readError) {
              diagLog(
                'pending visibility check failed ${readError.runtimeType}',
              );
              state.chats = state.chats.where((c) => c.id != chat).toList();
            }
          }
        }
      }
    }
    if (deferred && attempt < 6 && !_delivery.closed) {
      _deleteRetry?.cancel();
      _deleteRetry = Timer(Duration(seconds: 2 << attempt), () {
        if (!_delivery.closed) enqueue(() => _resumeDeletes(attempt + 1));
      });
    }
  }

  Future<void> _deleteChat(String chatId) async {
    if (await db.has('kv', '$_deletePrefix/$chatId')) {
      await _resumeDeletes();
      if (await db.has('kv', '$_deletePrefix/$chatId')) {
        throw StateError('previous deletion pending');
      }
    }
    final rows = await db.msgs(chatId);
    // Finish all fallible marker writes before changing any live message.
    for (final m in rows) {
      final local = m['id'] as String;
      if (m['status'] == 'received' &&
          m['from'] is String &&
          local.startsWith('${m['from']}.') &&
          m['att'] == null &&
          m['text'] is String) {
        await db.put('kv', _deletedTextKey(local), true);
      }
    }
    final ids = rows.map((m) => m['id'] as String).toSet();
    final inbox = await mobile._snapshotInbox(chatId);
    await db.put('kv', '$_deletePrefix/$chatId', {
      'inbox': inbox,
      'chat': chatId,
      'ids': ids.toList(),
    });
    await _finishDelete(chatId, ids, inbox);
    try {
      await _compactMarkers();
    } catch (error) {
      diagLog('marker compaction deferred ${error.runtimeType}');
    }
  }

  Future<void> _finishDelete(String chatId, Set<String> ids, List inbox) async {
    final rows = await db.msgs(chatId, includeDeleting: true);
    await mobile._discardChatInbox(inbox);
    final newer = rows.any((m) => !ids.contains(m['id']));
    if (!newer) {
      _chatRepairs.remove(chatId)?.cancel();
      await db.del('kv', '$_previewPrefix/$chatId');
    }
    for (final m in rows) {
      if (!ids.contains(m['id'])) continue;
      final att = m['att'];
      if (att is Map && att['attId'] is String) {
        await db.del('blobs', att['attId'] as String);
      }
      await xftp._remove(m);
      await db.delMsg(m['id'] as String);
    }
    if (!newer) await db.del('chats', chatId);
    for (final msg in state.msgs(chatId) ?? const <Msg>[]) {
      if (ids.contains(msg.id)) {
        msg.unsent = true;
        state.outbox.remove(msg.id);
      }
    }
    if (!newer) {
      state.messages.remove(chatId);
      loaded.remove(chatId);
      state.chats = state.chats.where((c) => c.id != chatId).toList();
    } else {
      state.msgs(chatId)?.removeWhere((m) => ids.contains(m.id));
    }
    await db.del('kv', '$_deletePrefix/$chatId');
  }

  Future<void> deleteContact(String id) async {
    state.livePositions.forget(id);
    _delivery.expiry.remove(id)?.cancel();
    _inviteJobs.remove(id);
    _acceptTimers.remove(id)?.cancel();
    contactOf(id)?.remove('acceptUntil');
    running.remove(id);
    if (documents.current?.peer == id) documents.cancel();
    if (state.call?.peer == id) calls.hangup();
    if (rtc.supported) await rtc._forget(id);
    await mobile._forget(id);
    await db.del('relays', id);
    await _deleteChat(id);
    final c = contactOf(id);
    disconnectPeer(id);
    state.contacts.remove(id);
    await db.del('contacts', id);
    await bluetoothReferences?.forget(id);
    if (c != null && c.ik != null) {
      try {
        await mesh.signalForget(hex(tagOf(c)));
      } catch (_) {}
    }
  }

  bool _changingProfile = false;
  bool _profileIncomplete = false;
  bool get profileIncomplete => _profileIncomplete;
  bool get _suspendTraffic => _changingProfile || _profileIncomplete;
  // Requested only by the scheduled Android job. A transfer can still be
  // running inside the SDK between two progress polls.
  bool get canAutoUpdate =>
      state.ready && state.settings.autoUpdate && !_delivery.closed &&
      !_suspendTraffic && !profileBusy && !xftp.busyForUpdate;

  bool get profileBusy =>
      mobile._submitting.isNotEmpty ||
      mobile._autoChanging ||
      mobile._disabling != null ||
      _changingProfile ||
      state.call != null ||
      groupCalls.busy ||
      documents.busy ||
      xftp._active.isNotEmpty ||
      _delivery.sending.keys.any((id) => state.outbox[id]?.att != null) ||
      _delivery.checks.isNotEmpty;
  bool recentRadioPeer(String id) {
    final peer = contactOf(id);
    return !state.settings.directMesh &&
        !state.settings.nearbyOff &&
        _hasRadio &&
        peer != null &&
        !peer.conflict &&
        _recent(peer);
  }

  String? localMedium(String id) {
    if (state.settings.nearbyOff) return null;
    try {
      return _localLink(id)?.medium;
    } on FormatException {
      return null;
    }
  }

  Future<void> changeSecurityProfile(
    SecurityProfile profile, {
    bool bridges = false,
    bool snowflake = false,
    bool onion = false,
    String webTunnel = '',
  }) async {
    if (mesh.isNative &&
        !mobile.supported &&
        !(state.settings.maximum && profile == SecurityProfile.balanced)) {
      throw UnsupportedError('Security profiles retired');
    }
    final tor = profile == SecurityProfile.maximum;
    bridges = tor && bridges;
    snowflake = false;
    onion = false;
    webTunnel = bridges ? canonicalWebTunnel(webTunnel) : '';
    if ((bridges || onion) && torGateway is! TorExtensions) {
      throw StateError('Tor extensions unavailable');
    }
    if (webTunnel.isNotEmpty && !validWebTunnel(webTunnel)) {
      throw const FormatException('WebTunnel');
    }
    final prefs = state.settings;
    if (profileBusy || _delivery.closed) throw RipploError('privacyBusy');
    if (profile == prefs.profile &&
        tor == prefs.torSmp &&
        prefs.torBridges == bridges &&
        prefs.torSnowflake == snowflake &&
        prefs.torOnion == onion &&
        mobile.webTunnel == webTunnel &&
        !profileIncomplete) {
      return;
    }
    _changingProfile = true;
    mobile.clearPrivateRoutes();
    final wasMaximum = prefs.maximum;

    final previous = prefs['securityProfile'];
    try {
      mobile._intent++;
      if (wasMaximum && profile != SecurityProfile.maximum) {
        await saveSettings({'torReadReceipts': false});
      }
      if (wasMaximum) await _pinTorOutbox();
      if (wasMaximum || !tor) await mobile._pauseForPrivacy();
      // Do not reopen an online path before the less restrictive choice is durable.
      if (wasMaximum && profile != SecurityProfile.maximum) {
        await db.put('kv', 'settings', {
          ...prefs,
          'securityProfile': profile.name,
          'hidden': true,
        });
      }
      prefs['securityProfile'] = profile.name;
      prefs.remove('torSmp');
      prefs['torBridges'] = bridges;
      prefs['torSnowflake'] = snowflake;
      prefs['torOnion'] = onion;
      mobile._webTunnel = webTunnel;
      if (prefs.maximum) {
        _stopPeers();
        _stopRelays();
        _visibilityTimer?.cancel();
        prefs.hidden = true;
        rtc._cancel();
        // Persist the restriction even if native shutdown or discovery
        // reconfiguration fails. Always attempt shutdown on a write failure.
        try {
          await _pinTorOutbox();
          await db.put('kv', 'settings', {
            ...prefs,
            'privateAlerts': true,
            'readReceipts': false,
            'autoAttachments': false,
            'autoVideoPreview': false,
          });
        } finally {
          if (!wasMaximum) await mobile._pauseForPrivacy();
        }
        await saveSettings({
          'hidden': true,
          'privateAlerts': true,
          'readReceipts': false,
          'autoAttachments': false,
          'autoVideoPreview': false,
        });
      } else if (!wasMaximum) {
        try {
          await saveSettings({});
        } catch (_) {
          prefs.put('securityProfile', previous);
          rethrow;
        }
      }
      if (wasMaximum || prefs.maximum || profileIncomplete) {
        if (mesh is MeshBridge) await _startTransport();
      }
      _profileIncomplete = false;
    } catch (_) {
      if (prefs.maximum || wasMaximum) _profileIncomplete = true;
      rethrow;
    } finally {
      mobile._applyProfile();
      _changingProfile = false;
      if (!profileIncomplete && (!prefs.maximum || prefs.torSmp)) {
        mobile._resumeAfterPrivacy();
      } else if (mobile._maintain) {
        // A maintenance tick may have observed the transition and stopped.
        mobile._scheduleMaintenance();
      }
      state.touch();
    }
  }

  Future<void> setPublicRelays(bool allow) async {
    if (profileBusy || _delivery.closed || allow) {
      throw RipploError('privacyBusy');
    }
    final prefs = state.settings;
    if (!allow) {
      prefs['publicRelays'] = false;
      _stopRelays();
      state.touch();
    }
    await db.put('kv', 'settings', {...prefs, 'publicRelays': allow});
    if (_delivery.closed || !identical(prefs, state.settings)) return;
    prefs['publicRelays'] = allow;
    state.touch();
    _scheduleRelays();
  }

  Future<void> saveSettings(Map<String, Object?> patch) async {
    if (patch['torReadReceipts'] == true &&
        (!state.settings.maximum || _suspendTraffic || torGateway == null)) {
      throw RipploError('privacyBusy');
    }
    if (state.settings.maximum) {
      for (final key in [
        'hidden',
        'privateAlerts',
        'readReceipts',
        'autoAttachments',
        'autoVideoPreview',
        'autoUpdate',
        'relayOnly',
        'directMesh',
      ]) {
        if (patch.containsKey(key) &&
            patch[key] !=
                const {
                  'hidden',
                  'privateAlerts',
                  'relayOnly',
                  'directMesh',
                }.contains(key)) {
          throw RipploError('privacyBusy');
        }
      }
    }
    if (patch['nearbyOff'] == true) patch = {...patch, 'hidden': true};
    if (patch['hidden'] == false && state.settings.nearbyOff) return;
    if (patch['relayOnly'] == true && !state.settings.relayOnly) {
      rtc._cancel();
      for (final id in state.contacts.keys.toList()) {
        documents.cancelInternet(id);
      }
    }
    for (final k in const [
      'lockNow',
      'buzzAlerts',
      'senderOnlyAlerts',
      'privateAlerts',
      'nearbyOff',
      'directMesh',
      'relayOnly',
      'updateWifiOnly',
      'hidePreviews',
      'hideActivity',
      'askVideo',
      'disableVideoPreviews',
      'fullGallery',
      'autoUpdate',
      'autoAttachments',
      'autoVideoPreview',
      'readReceipts',
      'torReadReceipts',
      'appLock',
      'hidden',
      'dev',
    ]) {
      if (patch[k] is bool) state.settings[k] = patch[k];
    }
    for (final key in ['buzzPulses', 'buzzRounds']) {
      final value = patch[key];
      if (value is int && value >= 1 && value <= (key == 'buzzPulses' ? 5 : 3)) {
        state.settings[key] = value;
      }
    }
    if (const {'soft', 'default', 'strong'}.contains(patch['buzzStrength'])) {
      state.settings['buzzStrength'] = patch['buzzStrength'];
    }
    if (mobile.supported && patch['autoUpdate'] is bool) {
      state.settings['githubUpdateOptIn'] = patch['autoUpdate'];
    }
    if (patch['readReceipts'] == false || patch['torReadReceipts'] == false) {
      _delivery.readRevision++;
      _delivery.readAttempts.clear();
      documents.current?.askRead = false;
      for (final timer in _delivery.readTimers.values) {
        timer.cancel();
      }
      _delivery.readTimers.clear();
      _delivery.readBackoff.clear();
      for (final chat in state.chats.toList()) {
        if (chat['unseenIds'] != null || chat['pendingReads'] != null) {
          chat.remove('unseenIds');
          chat.remove('pendingReads');
          await persistChat(chat);
        }
      }
    }
    if (patch['hidden'] is bool) _visibilityTimer?.cancel();
    if (patch['hidden'] == false) {
      _visibilityClock..reset()..start();
      _visibilityTimer = Timer(const Duration(minutes: 10), () {
        if (!_delivery.closed) fire(saveSettings({'hidden': true}));
      });
      for (final n in state.neighbors.toList()) {
        sendHello(n.node, !truthy(n['card']));
      }
    }
    if (patch['hidden'] == true) {
      for (final n in state.neighbors.toList()) {
        final card = n['card'];
        final c = card is Map ? contactOf(card['id'] as String?) : null;
        if (c == null || truthy(c.request)) {
          fire(mesh.sendApp(n.node, utf8('{"t":"bye"}')));
        }
      }
    }
    if (patch['hidden'] is bool) {
      await mesh.setHello(b64(me.card), state.settings.hidden);
    }
    await db.put('kv', 'settings', {
      ...state.settings,
      if (mesh is MeshBridge) 'hidden': true,
    });
    if (mesh is MeshBridge) {
      if (patch.containsKey('privateAlerts') || patch.containsKey('senderOnlyAlerts')) {
        await mesh.setSecure(state.settings.appLock);
      }
      if (patch.keys.any(const {'nearbyOff', 'directMesh'}.contains)) {
        await _startTransport();
      }
    }
  }

  ({Msg m, List<String> recips}) newOutgoing(
    String chatId,
    Map<String, Object?> extra,
  );
  Future<void> fanout(
    Msg m,
    Map<String, Object?> body,
    List<String> recips, {
    bool radio = false,
  });
  Map<String, Object?> textBody(Msg m, String? group);
  Map<String, Object?>? localRef(String chatId, String localId);
  Map<String, Object?>? parseRe(Object? raw);
  Future<Map<String, Object?>?> _verifiedReply(
    String chatId,
    Object? raw, {
    bool reaction = false,
  });
  Future<({bool ok, int? hops})> sendDevLog(String to, String text);
  Future<void> queueDevLog(String to, String text);
  Future<void> flushPendingLogs();
  int get pendingLogCount;
  void deleteDevLog(String id);
  Future<Msg> sendText(String chatId, Object? text, [String? replyTo]);
  Future<Msg> sendAttachment(
    String chatId,
    AttFile file,
    String kind, {
    String? name,
    num? duration,
    List<Object?>? wave,
    Object? caption,
    String? album,
    String? replyTo,
  });
  Future<void> runAttachment(Msg m, Uint8List bytes, List<String> recips);
  Future<void> retry(String msgId);
  void _reviewLocalOutbox();
  void resendFor(String id, {bool radio = false});
  void clearTyping(String chatId, String from);
  void onTyping(Contact c, Map<String, Object?> msg);
  Future<void> sendTyping(String chatId);
  Future<void> onAppMessage(String f, Object? msg, {int? localArrival});
  Future<void> receive(
    Map<String, Object?> m,
    String preview, [
    String? notifyBody,
    int? localArrival,
  ]);
  Future<void> onGroup(String f, Map<String, Object?> msg);
  Future<void> removeMessage(String chatId, String localId);
  Future<void> flushUnsends();
  Future<void> unsendMessage(String chatId, String localId);
  Future<ObsList<Msg>> loadMessages(String chatId);
  void markRead(
    String chatId, {
    Set<String>? visibleIds,
    bool clearUnread = true,
  });
  Future<Chat> createGroup(
    String name,
    List<String> memberIds, {
    String description = '',
    bool announcements = false,
  });
  Future<void> dropExpired();
  Future<void> discard(String aid);
  int pendingBytes();
  Future<void> onChunk(Packet p);
  Future<void> tryFinish(String aid);

  Future<void> onSealed(Uint8List payload, {bool durable = false});
  Future<void> handleOpened(Map<String, Object?> rec);
  Future<void> processOpened(
    Opened r,
    bool silent, {
    int? localArrival,
    SealedLink? reply,
  });
  Future<void> processOpenedInner(
    Opened r, {
    int? localArrival,
    SealedLink? reply,
  });
  Future<void> onOpenFailed(Object e);
  Future<Contact> addContact({
    required String id,
    required String name,
    required String ik,
    required String? card,
    required String addedVia,
    String? request,
    String? token,
  });
  Future<Contact> learnCard(ParsedCard v, String via, [String? token]);
  void markConflicts(String name, String id);
  Future<Contact?> addCard(Uint8List raw, String via, [String? token]);
  Future<Contact?> addContactFromLink(String text, [String via = 'link']);
  Future<void> becomeContact(Contact c, String via);
  Future<Contact?> invite(Person person);
  Future<Contact?> acceptRequest(String id);
  Future<void> declineRequest(String id);
  Future<void> onApp(Packet p, String from);
  Future<String> proveOnce(Contact c, String node);
  Future<bool> verifyNearby(String id);
  Future<bool> setVerified(String id, String level);
  Future<bool> verifyByQr(String id, Object? scanned);
  Future<void> markVerified(String id);
  Future<String> safetyNumber(String id);
  Future<void> discoverRound({
    required Map<String, Object?> payload,
    required int timeout,
    required int quiet,
  });
  Future<void> refreshPeople();
  Future<void> searchPeople(Object? raw);
  void onReply(Packet p);
  void onDiscover(Packet p);
}

class Core extends _Base with _Msgs, _Contacts {
  Future<void> moderate(
    String group,
    String action,
    String target, {
    Object? value,
    String? message,
  }) => _moderate(group, action, target, value: value, message: message);
  Core({
    required super.mesh,
    super.relayAdapter,
    super.dbName,
    super.state,
    super.notifier,
    super.timing,
    super.audio,
    super.camera,
    super.raw,
    super.mobileFactory,
    super.overlaySmpProvider,
    super.overlayCallProvider,
    super.legacyRouteAdapters,
    super.torGateway,
    super.rtcFactory,
  });
}

String canonicalWebTunnel(String value) {
  final line = value
      .trim()
      .replaceFirst(RegExp(r'^Bridge[ \t]+', caseSensitive: false), '')
      .replaceAll(RegExp(r'[ \t]+'), ' ');
  // Tor bridge options are key/value arguments. Keep a single wire form
  // for Android regardless of the order in the imported line.
  final fields = line.split(' ');
  if (fields.length == 5 &&
      fields[0] == 'webtunnel' &&
      fields[3].startsWith('ver=') &&
      fields[4].startsWith('url=')) {
    return [...fields.take(3), fields[4], fields[3]].join(' ');
  }
  return line;
}

bool validWebTunnel(String value) {
  final line = canonicalWebTunnel(value);
  if (line.length > 1024) return false;
  final match = RegExp(
    r'^webtunnel (\[[a-fA-F0-9:]+\]|[0-9.]+):([0-9]{1,5}) [A-Fa-f0-9]{40} url=https://([A-Za-z0-9.-]+)(?::([0-9]{1,5}))?/[A-Za-z0-9._~/-]+(?: ver=[0-9]+(?:\.[0-9]+)*)?$',
  ).firstMatch(line);
  if (match == null) return false;
  final endpoint = match[1]!;
  final ipv6 = endpoint.startsWith('[');
  final ip = InternetAddress.tryParse(
    ipv6 ? endpoint.substring(1, endpoint.length - 1) : endpoint,
  );
  if (ip == null || (ip.type == InternetAddressType.IPv6) != ipv6) return false;
  for (final port in [match[2]!, match[4] ?? '443']) {
    final n = int.parse(port);
    if (n < 1 || n > 65535) return false;
  }
  return match[3]!
      .split('.')
      .every(
        (s) =>
            s.isNotEmpty &&
            s.length <= 63 &&
            !s.startsWith('-') &&
            !s.endsWith('-'),
      );
}
