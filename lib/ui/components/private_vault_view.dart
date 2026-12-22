import 'dart:async';
import 'package:flutter/services.dart' show MethodChannel;
import 'call_overlay.dart' show secondaryPipAction;
import 'dart:typed_data';
import 'dart:ui' as graphics;
import 'dart:convert' as convert;
import '../../core/alternate_chat.dart';
import '../../core/alternate_call.dart';
import '../../core/call_audio_engine.dart';
import '../../simplex/chat.dart';
import '../../core/diagnostic_log.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/app_instances.dart' as api;
import '../../core/private_vault.dart';
import '../../mesh/native_mesh_bridge.dart' show RecoveryPrivacy;
import '../../translations.dart';
import '../shared_widgets.dart';
import '../ui_request_state.dart';
import 'recovery_window.dart';
import 'chat_document.dart';
import '../views/conversation_view.dart';

part 'vault_preview.dart';
part 'alternate_pip.dart';

String _l(String en, String ro) => locale.value == 'ro' ? ro : en;

bool _networkAllowed() =>
    !api.state.settings.maximum &&
    !api.core.internet.radioOnly &&
    api.state.settings.appLock;
bool _incomingAllowed() =>
    _networkAllowed() &&
    !api.state.settings.relayOnly &&
    api.state.call == null &&
    !api.core.groupCalls.busy;
Future<bool> _alert(String action) async =>
    await ChatDocuments.channel.invokeMethod<bool>('secondaryAlert', action) ==
    true;
bool _opening = false;
Future<void> showPrivateVault(BuildContext context, {bool pick = false}) async {
  if (_opening) return;
  final vault = api.core.privateVault;
  final device = api.core.mesh;
  if (vault == null || device is! RecoveryPrivacy) return;
  _opening = true;
  final window = RecoveryWindow();
  Notebook? session;
  final previous = ui.hideTabs;
  try {
    await window.protect(device as RecoveryPrivacy);
    final file = pick ? await ChatDocuments.pick() : null;
    if ((pick && file == null) || !context.mounted) return;
    session = await vault.open(() => device.authenticate(t('unlockReason')));
    if (!context.mounted ||
        session == null ||
        !session.valid ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    if (file != null) {
      await vault.importFile(session, file.name, file.bytes);
      if (!context.mounted ||
          !session.valid ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        return;
      }
    }
    ui.hideTabs = true;
    await showGeneralDialog<void>(
      context: context,
      transitionDuration: Duration.zero,
      pageBuilder: (ctx, _, _) => VaultPage(
        vault: vault,
        session: session,
        onExit: () {
          final route = ModalRoute.of(ctx);
          if (route != null && route.isActive) {
            Navigator.of(ctx).removeRoute(route);
          }
        },
      ),
    );
  } catch (_) {
    if (context.mounted) toast(t('saveFailed'));
  } finally {
    session?.lock();
    window.release();
    ui.hideTabs = previous;
    _opening = false;
  }
}

/// In PIN mode this is a child of the lock screen. Never unlock the shell or
/// read contacts, private rooms, or primary notes in that mode.
class VaultPage extends StatefulWidget {
  const VaultPage({
    super.key,
    required this.vault,
    required this.onExit,
    this.session,
  });
  final PrivateVault vault;
  final Notebook? session;
  final VoidCallback onExit;
  @override
  State<VaultPage> createState() => _VaultPageState();
}

class _VaultPageState extends State<VaultPage> with WidgetsBindingObserver {
  void _redraw() {
    if (mounted && !closed) setState(() {});
  }

  String? _mini;
  bool _callOnly = false;
  bool _covered = false;
  int _visibilityEpoch = 0;
  bool get _holding => account?.holding == true;
  final text = TextEditingController(), repeat = TextEditingController();
  final _cursor = <int, int>{};
  bool _mediaAllowed() =>
      !closed &&
      (account?.valid == true || _holding) &&
      api.state.call == null &&
      !api.core.groupCalls.busy &&
      !api.state.settings.relayOnly &&
      audioSupported();
  late final AlternateCall av = AlternateCall(
    permitted: _mediaAllowed,
    signal: (id, body) => account!.sendControl(id, body),
    audio: () => createAudio(),
    changed: () {
      if (mounted && !closed) {
        setState(() {});
        if (_callOnly && !av.active) scheduleMicrotask(_exit);
      }
    },
  );
  AlternateChat? account;
  List<SxContact> people = [];
  List<SxText> recent = [];
  SxContact? contact;
  String? invitation;
  bool networkBusy = false, monitor = false, leaving = false;
  bool get allowed =>
      !api.state.settings.maximum &&
      !api.core.internet.radioOnly &&
      api.state.settings.appLock;
  Notebook? book;
  List<VaultFile> files = [];
  String? openedChat;
  bool confirmRemoval = false;
  VaultFile? preview;
  VaultFile? target;
  List<String> notes = [];
  List<Map<String, dynamic>> rooms = [];
  String? selected, error;
  bool busy = false, configured = false, closed = false, setup = false;
  int duration = 0, revision = -1;
  int? deleting;
  Timer? pulse, idle;
  bool get main => widget.session != null && book?.alternate == false;
  PrivateRooms? get service => main ? api.core.privateRooms : null;

  @override
  void initState() {
    super.initState();
    book = widget.session;
    WidgetsBinding.instance.addObserver(this);
    _reset();
    if (book != null) unawaited(_run(() async {}));
    pulse = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || closed) return;
      if (widget.vault.closed || (!_holding && book != null && !book!.valid)) {
        _exit();
        return;
      }
      if (account != null && !account!.valid && !_holding) {
        _exit();
        return;
      }
      if (av.active && !_mediaAllowed()) av.end();
      if (account?.running == true &&
          (selected == 'inbox' || av.active) &&
          !networkBusy &&
          (!busy || _holding) &&
          (av.active || pulse!.tick % 4 == 0)) {
        unawaited(_refresh());
      }
      if (!main) return;
      final now = DateTime.now().millisecondsSinceEpoch;
      if (rooms.any((e) => e['end'] != 0 && e['end'] <= now)) {
        setState(() {
          rooms.removeWhere((e) => e['end'] != 0 && e['end'] <= now);
          if (selected != null &&
              selected != 'new' &&
              selected != 'manage' &&
              !rooms.any((e) => e['id'] == selected)) {
            _select(null);
          }
        });
        unawaited(service?.sweep());
      }
      if (!busy && service?.revision != revision) {
        unawaited(_run(() async {}));
      } else if (rooms.any((e) => e['end'] != 0)) {
        setState(() {});
      }
    });
  }

  void _reset() {
    idle?.cancel();
    idle = Timer(const Duration(minutes: 2), () {
      if (av.stage == SecondaryStage.live) {
        _reset();
      } else {
        _exit();
      }
    });
  }

  void _clear() {
    _finishMini();
    final incoming =
        leaving &&
            monitor &&
            av.stage == SecondaryStage.incoming &&
            av.incomingItem != null
        ? (peer: av.peer, item: av.incomingItem!)
        : null;
    if (av.active && incoming == null) av.end();
    av.dispose();
    final old = account;
    account = null;
    final retained =
        leaving &&
        monitor &&
        old != null &&
        old.retain(people, _alert, incoming: incoming);
    people = [];
    recent = [];
    contact = null;
    invitation = null;
    if (old != null && !retained) {
      unawaited(
        old.close().catchError((Object error) {
          diagLog('alternate session stop failed ${error.runtimeType}');
        }),
      );
    }
    pulse?.cancel();
    idle?.cancel();
    if (book == null) widget.vault.lock();
    book?.lock();
    text.clear();
    repeat.clear();
    files = [];
    target = null;
    rooms = [];
    notes = [];
    closed = true;
  }

  void _exit() {
    if (!mounted || closed) return;
    setState(_clear);
    widget.onExit();
  }

  void _coverActiveCall() {
    if (!mounted ||
        closed ||
        !_mediaAllowed() ||
        account?.holdCall(av) != true) {
      _exit();
      return;
    }
    _visibilityEpoch++;
    leaving = true;
    _covered = true;
    _callOnly = true;
    text.clear();
    repeat.clear();
    invitation = null;
    contact = null;
    recent = [];
    notes = [];
    error = null;
    av.visibility(true);
    _redraw();
  }

  Future<void> _revealCall() async {
    final epoch = _visibilityEpoch;
    final pin = text.text;
    text.clear();
    final authenticated = await widget.vault.enter(pin);
    if (authenticated == null) throw StateError('locked');
    try {
      if (!mounted ||
          closed ||
          epoch != _visibilityEpoch ||
          !_holding ||
          !authenticated.sameAlternate(book!) ||
          !authenticated.valid ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        return;
      }
      _covered = false;
      error = null;
    } finally {
      authenticated.lock();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (closed) return;
    if (state == AppLifecycleState.resumed) {
      leaving = false;
      av.visibility(false);
      return;
    }
    if (_mini != null &&
        av.active &&
        (state == AppLifecycleState.inactive ||
            state == AppLifecycleState.resumed)) {
      return;
    }
    if (av.stage == SecondaryStage.live &&
        state != AppLifecycleState.detached) {
      if (state == AppLifecycleState.inactive) return;
      _coverActiveCall();
      return;
    }
    if (state != AppLifecycleState.resumed) {
      leaving = state != AppLifecycleState.detached;
      _exit();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (!closed) _clear();
    text.dispose();
    repeat.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() work) async {
    if (busy || closed) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await work();
      if (!mounted || closed || book == null || _holding) return;
      final current = book!;
      final values = await current.notes();
      final items = main ? await widget.vault.files(current) : <VaultFile>[];
      final store = service;
      final version = store?.revision ?? 0;
      final list = await store?.list(current, selected: selected ?? '');
      final exists = main && await widget.vault.configured;
      if (!mounted || closed || !current.valid) return;
      files = items;
      notes = values;
      rooms = list ?? [];
      revision = version;
      configured = exists;
    } catch (_) {
      if (mounted && !closed) {
        error = book == null || _covered
            ? _l(
                'Access unavailable. Try again later.',
                'Acces indisponibil. Încearcă mai târziu.',
              )
            : _l(
                'Operation incomplete. Check saved items before retrying.',
                'Operație incompletă. Verifică ce s-a salvat înainte de a reîncerca.',
              );
      }
    } finally {
      if (mounted && !closed) setState(() => busy = false);
    }
  }

  void _select(String? id) {
    for (final room in rooms) {
      room.remove('messages');
    }
    text.clear();
    repeat.clear();
    deleting = null;
    setup = false;
    target = null;
    contact = null;
    recent = [];
    invitation = null;
    selected = id;
    error = null;
  }

  String _name(String id) =>
      api.core.contactOf(id)?.name ?? _l('Unavailable', 'Indisponibil');
  String _roomName(Map row) => row['rev'] == null
      ? _name(row['peer'])
      : api.core.chatOf(row['peer'])?.name ?? _l('Group', 'Grup');
  String _remaining(Map row) {
    final end = row['end'] as int;
    return end == 0
        ? _l('Hidden chat', 'Conversație ascunsă')
        : 'Burner · ${Duration(milliseconds: (end - DateTime.now().millisecondsSinceEpoch).clamp(0, 86400000)).toString().split('.').first}';
  }

  Widget _button(
    String title,
    Future<void> Function() action, {
    bool danger = false,
  }) => RBtn(
    text: title,
    block: true,
    kind: danger ? RBtnKind.danger : RBtnKind.ghost,
    onTap: busy ? null : () => _run(action),
  );

  List<Widget> _pin() => [
    RHint(
      setup
          ? _l(
              '8–16 digits, different from your device PIN. Opens a separate notebook and optional SimpleX account. No recovery.',
              '8–16 cifre, diferite de PIN-ul telefonului. Deschide un caiet separat și un cont SimpleX opțional. Fără recuperare.',
            )
          : _l('Enter PIN', 'Introdu PIN-ul'),
    ),
    RField(
      privateInput: true,
      controller: text,
      obscure: true,
      keyboardType: TextInputType.number,
      maxLength: 16,
      enabled: !busy,
      hint: 'PIN',
    ),
    if (setup)
      RField(
        privateInput: true,
        controller: repeat,
        obscure: true,
        keyboardType: TextInputType.number,
        maxLength: 16,
        enabled: !busy,
        hint: _l('Repeat PIN', 'Repetă PIN-ul'),
      ),
    _button(setup ? _l('Save PIN', 'Salvează PIN-ul') : t('unlock'), () async {
      final pin = text.text;
      final confirmation = repeat.text;
      text.clear();
      repeat.clear();
      if (setup) {
        if (!PrivateVault.validPin(pin) || pin != confirmation) {
          error = _l(
            'Check the length and repeat the same PIN.',
            'Verifică lungimea și repetă același PIN.',
          );
          return;
        }
        await widget.vault.configure(book!, pin);
        setup = false;
      } else {
        final opened = await widget.vault.enter(pin);
        if (opened == null) throw StateError('locked');
        if (!mounted || closed) {
          opened.lock();
          return;
        }
        book = opened;
        final resumed = await AlternateChat.resume(opened);
        if (resumed != null) {
          if (closed || !mounted) {
            await resumed.close();
            return;
          }
          account = resumed;
          monitor = true;
          _select('inbox');
          _cursor.addAll(resumed.resumeCursors);
          await _refresh();
        }
      }
    }),
  ];

  Future<void> _refresh() async {
    final current = account;
    final peer = contact;
    if (current == null || networkBusy) return;
    networkBusy = true;
    try {
      if (current.holding) {
        await current.pollHeld(av, _cursor);
        return;
      }
      final contacts = [...await current.contacts(), ...await current.groups()];
      if (av.group && !contacts.any((c) => c.id == av.peer)) {
        av.end(remote: true);
      }
      for (final c in contacts) {
        if (av.group && av.peer == c.id) {
          try {
            av.checkRoom(await current.roster(c.id));
          } catch (e) {
            if (!current.holding) av.end(remote: true);
            rethrow;
          }
        }
        if (c.id == 0 ||
            c.latest == 0 ||
            _cursor[c.id] == c.latest ||
            !_mediaAllowed()) {
          continue;
        }
        final last = _cursor[c.id] ?? 0;
        if (last == 0 && c.unread == 0 && current.ringingPeer != c.id) {
          _cursor[c.id] = c.latest;
          continue;
        }
        if (c.id < 0) {
          final signals = await current.signals(c.id);
          final next = signals.where((m) => m.item.id > last).toList();
          if (next.isNotEmpty) {
            final roster = await current.roster(c.id);
            for (final e in next) {
              if (closed || !mounted) return;
              await av.inputRoom(c.id, roster, e);
            }
          }
          _cursor[c.id] = c.latest;
          continue;
        }
        final items = await current.history(c.id);
        for (final m in items) {
          if (closed || !mounted) return;
          if (m.id > last && m.body.startsWith(AlternateCall.prefix)) {
            await av.input(c.id, m);
          }
        }
        _cursor[c.id] = c.latest;
      }
      final messages = peer == null
          ? <SxText>[]
          : await current.history(peer.id);
      if (!mounted || closed || current != account || peer != contact) return;
      setState(() {
        people = contacts;
        recent = messages;
      });
    } catch (error) {
      if (mounted && !closed) {
        setState(() => this.error = _l('Refresh failed', 'Actualizare eșuată'));
      }
    } finally {
      networkBusy = false;
    }
  }

  Future<void> _callAction([bool? video]) async {
    final permissions = await api.core.mesh.checkPermissions();
    if (!mounted || closed || !_mediaAllowed()) return;
    if (permissions['microphone'] != 'granted') {
      error = _l(
        'Allow microphone access in Android settings first.',
        'Permite întâi microfonul în setările Android.',
      );
      return;
    }
    if (video == null) {
      if (av.group) {
        av.checkRoom(await account!.roster(av.peer));
        if (!av.group) return;
      }
      await av.accept();
    } else {
      final id = contact!.id;
      if (id < 0) {
        final members = await account!.roster(id);
        if (!AlternateRooms.supported(members)) {
          error = _l(
            'Calls require 2–4 active group members.',
            'Apelurile necesită 2–4 membri activi în grup.',
          );
          return;
        }
        await av.dialRoom(id, members, video);
      } else {
        await av.dial(id, video);
      }
    }
  }

  String get disclosure => _l(
    'Direct WebRTC can reveal your IP to the peer and STUN service. Compatible Messenger profiles only. Camera starts off.',
    'WebRTC direct poate dezvălui IP-ul interlocutorului și serviciului STUN. Doar profiluri Messenger compatibile. Camera pornește oprită.',
  );
  String get roomDisclosure => _l(
    '2–4 members. Call invitations and connection details, including IP addresses, are visible to the entire group. The call ends when the initiator leaves.',
    '2–4 membri. Invitațiile și datele de conexiune, inclusiv adresele IP, sunt vizibile întregului grup. Apelul se termină când inițiatorul pleacă.',
  );
  List<Widget> _callView() {
    final peer = people.where((c) => c.id == av.peer).firstOrNull;
    final frame = av.frame;
    return [
      RLabel(peer?.name ?? 'SimpleX'),
      if (av.group) RHint(roomDisclosure),
      if (av.group && av.stage == SecondaryStage.incoming) RHint(av.initiator),
      RHint(switch (av.stage) {
        SecondaryStage.incoming =>
          av.video
              ? _l('Incoming video call', 'Apel video primit')
              : _l('Incoming audio call', 'Apel audio primit'),
        SecondaryStage.outgoing => _l('Calling…', 'Se apelează…'),
        SecondaryStage.connecting => _l('Connecting…', 'Conectare…'),
        SecondaryStage.live =>
          av.reconnecting
              ? ''
              : _l('WebRTC channel connected', 'Canal WebRTC conectat'),
        _ => '',
      }),
      if (av.stage == SecondaryStage.incoming) ...[
        RHint(disclosure),
        _button(_l('Accept', 'Acceptă'), () => _callAction()),
      ],
      if (av.stage == SecondaryStage.live) ...[
        if (av.reconnecting) RHint(_l('Reconnecting…', 'Reconectare…')),
        _button(t('callPip'), _enterMini),
        if (frame != null) _PrivateFrame(frame),
        for (final member in av.participants.entries) ...[
          RLabel(member.value),
          if (av.images[member.key] case final image?) _PrivateFrame(image),
        ],
        _button(
          av.muted
              ? _l('Unmute', 'Pornește microfonul')
              : _l('Mute', 'Oprește microfonul'),
          () async => av.mute(),
        ),
        if (av.cameraInterrupted)
          RHint(
            _l(
              'Camera unavailable. Audio continues.',
              'Camera nu este disponibilă. Apelul audio continuă.',
            ),
          ),
        if (av.video && av.showCamera) ...[
          RHint(
            _l(
              'When enabled, the camera keeps transmitting even with the screen locked. Applies to this call only.',
              'Dacă activezi opțiunea, camera transmite și cu ecranul blocat. Doar pentru acest apel.',
            ),
          ),
          _button(
            av.keepCamera
                ? _l('Stop camera when locked', 'Oprește camera la blocare')
                : _l(
                    'Keep camera on in background',
                    'Menține camera activă în fundal',
                  ),
            () async {
              final enable = !av.keepCamera;
              await av.setCameraRetention(
                enable
                    ? _l(
                        'Call in progress · Camera active',
                        'Apel în curs · Cameră activă',
                      )
                    : null,
              );
              if (enable && !av.keepCamera) {
                error = _l(
                  'Android did not allow background video.',
                  'Android nu a permis camera în fundal.',
                );
              }
            },
          ),
        ],
        if (av.video)
          _button(
            av.showCamera
                ? _l('Stop camera', 'Oprește camera')
                : _l('Start camera', 'Pornește camera'),
            av.toggleCamera,
          ),
      ],
      RBtn(
        text: av.stage == SecondaryStage.incoming
            ? _l('Decline', 'Respinge')
            : _l('End call', 'Închide apelul'),
        kind: RBtnKind.danger,
        onTap: () => av.end(),
      ),
    ];
  }

  List<Widget> _inbox() {
    final client = account!;
    final rules = client.policy;
    final peer = contact;
    if (!client.running) {
      return [
        RHint(
          _l(
            'Separate SimpleX account. Direct relay access while open. SimpleX encryption only. Messenger contacts and Signal sessions are separate.',
            'Cont SimpleX separat. Acces direct la relee cât timp este deschis. Doar criptare SimpleX. Contactele și sesiunile Signal ale Messenger sunt separate.',
          ),
        ),
        if (rules != null) ...[
          Text(rules.providers),
          Text(rules.text),
          if (client.name == null)
            RField(
              privateInput: true,
              controller: text,
              maxLength: 40,
              hint: _l('Display name', 'Nume afișat'),
            ),
          _button(
            _l(
              'Accept terms and connect',
              'Acceptă condițiile și conectează-te',
            ),
            () async {
              await client.connect(text.text);
              if (!mounted || closed) return;
              text.clear();
              await _refresh();
            },
          ),
        ],
      ];
    }
    return [
      RLabel(peer?.name ?? client.name ?? 'SimpleX'),
      if (av.failed) RHint(_l('Call interrupted', 'Apel întrerupt')),
      if (peer == null) ...[
        RHint(
          _l(
            'Generic incoming call alerts may appear on the lock screen. Enter PIN to answer. Optional alerts keep this account in memory with a visible Android service until you close it or unlock the main profile. Android may suspend or stop it.',
            'Apelurile pot apărea anonim pe ecranul blocat. Introdu PIN-ul pentru a răspunde. Alertele opționale mențin contul în memorie cu serviciu Android vizibil până la închidere sau deblocarea profilului principal. Android îl poate suspenda sau opri.',
          ),
        ),
        _button(
          monitor
              ? _l('Disable alerts', 'Oprește alertele')
              : _l('Enable alerts', 'Activează alertele'),
          () async {
            if (!monitor && !await _alert('start')) {
              error = _l(
                'Allow notifications in Android settings.',
                'Permite notificările în setările Android.',
              );
              return;
            }
            if (monitor || closed || !mounted) {
              await _alert('clear');
              monitor = false;
              return;
            }
            var ready = false;
            try {
              for (var i = 0; i < 20 && mounted && !closed; i++) {
                if (await _alert('running')) {
                  ready = mounted && !closed;
                  break;
                }
                await Future<void>.delayed(const Duration(milliseconds: 100));
              }
            } finally {
              if (!ready) await _alert('clear');
            }
            if (!ready) {
              error = _l(
                'Android did not start background alerts.',
                'Android nu a pornit alertele în fundal.',
              );
              return;
            }
            client.watchService(_alert, allowCalls: _incomingAllowed);
            monitor = true;
          },
        ),
        _button(_l('Create invitation', 'Creează invitație'), () async {
          invitation = await client.invite();
        }),
        if (invitation != null) SelectableText(invitation!),
        RField(
          privateInput: true,
          controller: text,
          maxLength: 4096,
          hint: _l(
            'SimpleX invitation or group name',
            'Invitație SimpleX sau nume de grup',
          ),
        ),
        _button(_l('Connect', 'Conectează-te'), () async {
          if (text.text.trim().startsWith('simplex:/contact#')) {
            await client.joinGroup(text.text);
          } else {
            await client.join(text.text);
          }
          if (!mounted || closed) return;
          text.clear();
          invitation = null;
          await _refresh();
        }),
        _button(
          _l(
            'Create group using the name above',
            'Creează grup cu numele de mai sus',
          ),
          () async {
            invitation = await client.createGroup(text.text);
            if (!mounted || closed) return;
            text.clear();
            await _refresh();
          },
        ),
        for (final c in people)
          REntry(
            LucideIcons.messageCircle,
            c.id < 0 ? '# ${c.name}' : c.name,
            subtitle: c.unread > 0
                ? RHint('${_l('Unread', 'Necitite')} · ${c.unread}')
                : null,
            opens: true,
            onTap: busy
                ? null
                : () => _run(() async {
                    contact = c;
                    invitation = null;
                    text.clear();
                    await _refresh();
                  }),
          ),
      ] else ...[
        if (_mediaAllowed()) ...[
          if (peer.id < 0) RHint(roomDisclosure),
          RHint(disclosure),
          Row(
            children: [
              Expanded(
                child: _button(
                  _l('Audio call', 'Apel audio'),
                  () => _callAction(false),
                ),
              ),
              Expanded(
                child: _button(
                  _l('Video call', 'Apel video'),
                  () => _callAction(true),
                ),
              ),
            ],
          ),
        ] else
          RHint(
            _l(
              'Direct calls unavailable under current settings.',
              'Apelurile directe nu sunt disponibile cu setările actuale.',
            ),
          ),
        if (peer.id < 0) ...[
          RHint(
            _l(
              'Only share the group link with intended members.',
              'Trimite linkul grupului doar membrilor doriți.',
            ),
          ),
          _button(_l('Group invitation', 'Invitația grupului'), () async {
            invitation = await client.groupLink(peer.id);
          }),
          if (invitation != null) SelectableText(invitation!),
        ],
        RHint(_l('Latest 100 items', 'Ultimele 100 de elemente')),
        for (final m in recent)
          if (m.body.isNotEmpty && !m.body.startsWith(AlternateCall.prefix))
            RCard(
              pad: true,
              children: [
                RHint(m.mine ? _l('You', 'Tu') : peer.name),
                Text(m.body),
              ],
            ),
        RField(
          privateInput: true,
          controller: text,
          maxLength: 2000,
          enabled: !busy,
          hint: _l('Message', 'Mesaj'),
        ),
        _button(_l('Send', 'Trimite'), () async {
          await client.send(peer.id, text.text);
          if (!mounted || closed) return;
          text.clear();
          await _refresh();
        }),
      ],
      _button(_l('Refresh', 'Reîmprospătează'), _refresh),
    ];
  }

  List<Widget> _home() => [
    if (!main && book?.alternate == true) ...[
      if (allowed)
        _button(_l('SimpleX messages', 'Mesaje SimpleX'), () async {
          final client = account ??= AlternateChat(book!, _networkAllowed);
          if (!client.running) await client.prepare();
          if (!mounted || closed) return;
          _select('inbox');
          if (client.running) await _refresh();
        })
      else
        RHint(
          _l(
            'Network profile unavailable under current privacy rules.',
            'Profilul online este indisponibil cu regulile actuale de confidențialitate.',
          ),
        ),
    ],
    if (main) ...[
      REntry(
        LucideIcons.lock,
        _l('Manage existing chats', 'Gestionează conversațiile existente'),
        opens: true,
        onTap: busy ? null : () => setState(() => _select('manage')),
      ),
      for (final c in api.state.chats.where((c) => c.vaultHidden))
        REntry(
          LucideIcons.messageCircle,
          c.type == 'group' ? c.name : _name(c.id),
          opens: true,
          onTap: busy ? null : () => setState(() => openedChat = c.id),
        ),
      RHint(
        _l(
          'Device only. Excluded from ordinary backups. Manage existing chats here. Private messages require compatible apps and paired SimpleX.',
          'Doar pe acest telefon. Exclus din copiile obișnuite. Gestionează aici conversațiile existente. Mesajele private necesită aplicații compatibile și asociere SimpleX.',
        ),
      ),
      RCard(
        children: [
          for (final row in rooms)
            REntry(
              LucideIcons.lock,
              _roomName(row),
              subtitle: RHint(_remaining(row)),
              opens: true,
              onTap: busy
                  ? null
                  : () => _run(() async {
                      _select(row['id']);
                    }),
            ),
          REntry(
            LucideIcons.messageCircle,
            _l('New private chat', 'Conversație privată nouă'),
            opens: true,
            onTap: busy ? null : () => setState(() => _select('new')),
          ),
        ],
      ),
      if (files.isNotEmpty) RLabel(_l('Private files', 'Fișiere private')),
      for (final f in files)
        RCard(
          pad: true,
          children: [
            Text(f.name),
            RHint(fileSizeLabel(f.size)),
            RBtn(
              text: _l('View', 'Vizualizează'),
              sm: true,
              onTap: busy ? null : () => setState(() => preview = f),
            ),
            if (target == f) ...[
              RHint(
                _l(
                  'Export creates a copy outside the vault.',
                  'Exportul creează o copie în afara seifului.',
                ),
              ),
              _button(_l('Export copy', 'Exportă copia'), () async {
                final data = await widget.vault.readFile(book!, f);
                if (mounted && !closed && book!.valid) {
                  final owner = book;
                  await ChatDocuments.saveBytes(
                    context,
                    f.name,
                    data,
                    current: () =>
                        !closed && identical(book, owner) && owner!.valid,
                  );
                }
              }),
              if (!confirmRemoval)
                RBtn(
                  text: t('delete'),
                  kind: RBtnKind.danger,
                  onTap: busy
                      ? null
                      : () => setState(() => confirmRemoval = true),
                )
              else
                _button(_l('Delete permanently', 'Șterge definitiv'), () async {
                  await widget.vault.deleteFile(book!, f);
                  target = null;
                }, danger: true),
              RBtn(
                text: t('cancel'),
                onTap: () => setState(() => target = null),
              ),
            ] else
              RBtn(
                text: _l('Manage', 'Gestionează'),
                onTap: busy
                    ? null
                    : () => setState(() {
                        confirmRemoval = false;
                        target = f;
                      }),
              ),
          ],
        ),
      if (api.state.settings.appLock && !configured)
        REntry(
          LucideIcons.keyRound,
          _l('Set alternate PIN', 'Configurează PIN alternativ'),
          onTap: busy
              ? null
              : () => setState(() {
                  _select(null);
                  setup = true;
                }),
        ),
      if (!api.state.settings.appLock)
        RHint(
          _l(
            'Enable App Lock to configure an alternate PIN.',
            'Activează blocarea aplicației pentru a configura un PIN alternativ.',
          ),
        ),
    ],
    RLabel(_l('Notes', 'Notițe')),
    RField(
      privateInput: true,
      controller: text,
      hint: _l('New note', 'Notiță nouă'),
      maxLength: 4096,
      maxLines: 3,
      enabled: !busy,
    ),
    _button(_l('Save note', 'Salvează notița'), () async {
      await book!.add(text.text);
      if (mounted && !closed) {
        text.clear();
        deleting = null;
      }
    }),
    for (int i = notes.length - 1; i >= 0; i--)
      RCard(
        pad: true,
        children: [
          Text(notes[i]),
          if (deleting == i) ...[
            _button(_l('Delete permanently', 'Șterge definitiv'), () async {
              await book!.remove(i, notes[i]);
              deleting = null;
            }, danger: true),
            RBtn(
              text: t('cancel'),
              onTap: busy ? null : () => setState(() => deleting = null),
            ),
          ] else
            RBtn(
              text: t('delete'),
              kind: RBtnKind.ghost,
              sm: true,
              onTap: busy ? null : () => setState(() => deleting = i),
            ),
        ],
      ),
  ];
  List<Widget> _create() {
    final ids = api.state.contacts.keys
        .where((id) => api.core.mobile.paired(id))
        .toList();
    return [
      RHint(
        _l(
          'Expiry starts now on both devices. Copies made by participants can survive. Choose a duration and contact.',
          'Expirarea se calculează de acum pe ambele telefoane. Participanții pot păstra copii. Alege durata și contactul.',
        ),
      ),
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final d in PrivateRooms.durations)
            RBtn(
              text: d == 0
                  ? _l('No expiry', 'Fără expirare')
                  : d == 900000
                  ? '15 min'
                  : '${d ~/ 3600000} h',
              sm: true,
              kind: d == duration ? RBtnKind.primary : RBtnKind.ghost,
              onTap: busy ? null : () => setState(() => duration = d),
            ),
        ],
      ),
      if (ids.isEmpty)
        RHint(
          _l(
            'No paired SimpleX contacts.',
            'Nu există contacte asociate prin SimpleX.',
          ),
        ),
      if (duration > 0)
        for (final g in api.state.chats)
          if (g.type == 'group' &&
              !g.excluded &&
              !g.frozen &&
              g.canPost(api.core.me.id) &&
              g.members?.isNotEmpty == true &&
              g.members!.every((p) => p is String && api.core.mobile.paired(p)))
            _button(_l('Group · ', 'Grup · ') + g.name, () async {
              final id = await service!.create(
                book!,
                g.id,
                duration: duration,
                revision: g.revision,
              );
              if (mounted && !closed) _select(id);
            }),
      for (final id in ids)
        _button(_name(id), () async {
          final room = await service!.create(book!, id, duration: duration);
          if (mounted && !closed) _select(room);
        }),
    ];
  }

  List<Widget> _thread() {
    final row = rooms.where((r) => r['id'] == selected).firstOrNull;
    if (row == null || row['messages'] == null) return [];
    final writable =
        row['rev'] == null ||
        service?.roster
                ?.call(row['peer'], row['rev'], null, false)
                ?.isNotEmpty ==
            true;
    return [
      RLabel(_roomName(row)),
      RHint(_remaining(row)),
      if (!writable)
        RHint(
          _l(
            'Membership or permissions changed. Sending is locked for this room.',
            'Componența sau permisiunile s-au schimbat. Trimiterea este blocată în această cameră.',
          ),
        ),
      for (final m in row['messages'] as List)
        RCard(
          pad: true,
          children: [
            RHint(
              m['mine'] == true
                  ? _l('You', 'Tu')
                  : _name(m['author'] ?? row['peer']),
            ),
            Text(m['text'] as String),
            if (m['pending'] is List)
              RHint(
                '${_l('Awaiting confirmations', 'Confirmări în așteptare')} · ${(m['pending'] as List).length}',
              ),
            if (m['mine'] == true)
              if (m['saved'] == true)
                RHint(
                  _l(
                    'Saved by recipient',
                    'Salvat pe telefonul destinatarului',
                  ),
                )
              else if (writable)
                _button(
                  _l('Unconfirmed · Retry', 'Neconfirmat · Reîncearcă'),
                  () => service!.retry(book!, selected!, m['id']),
                ),
          ],
        ),
      if (writable)
        RField(
          privateInput: true,
          controller: text,
          maxLength: 2000,
          enabled: !busy,
          hint: _l('Private message', 'Mesaj privat'),
        ),
      if (writable)
        _button(_l('Send', 'Trimite'), () async {
          await service!.send(book!, selected!, text.text);
          if (mounted && !closed) text.clear();
        }),
    ];
  }

  @override
  Widget build(BuildContext context) {
    if (_covered) {
      return ColoredBox(
        color: context.rc.bg,
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              RLabel(_l('Call in progress', 'Apel în curs')),
              if (av.keepCamera) RHint(_l('Camera active', 'Cameră activă')),
              if (av.showCamera)
                _button(
                  _l('Stop camera', 'Oprește camera'),
                  () async => av.stopCamera(),
                ),
              if (!av.muted)
                _button(
                  _l('Mute', 'Oprește microfonul'),
                  () async => av.mute(),
                ),
              RField(
                privateInput: true,
                controller: text,
                obscure: true,
                keyboardType: TextInputType.number,
                maxLength: 16,
                enabled: !busy,
                hint: 'PIN',
              ),
              if (error != null) RHint(error!),
              _button(_l('Return to call', 'Revino la apel'), _revealCall),
              RBtn(
                text: _l('End call', 'Închide apelul'),
                kind: RBtnKind.danger,
                onTap: () => av.end(),
              ),
            ],
          ),
        ),
      );
    }
    if (_mini != null) return AlternatePipView(av);
    if (_callOnly) {
      return ColoredBox(
        color: context.rc.bg,
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (error != null) RHint(error!),
              if (av.active) ..._callView(),
            ],
          ),
        ),
      );
    }
    if (!closed && main && preview != null) {
      final file = preview!;
      return Listener(
        onPointerDown: (_) => _reset(),
        child: VaultPreview(
          file: file,
          read: () => widget.vault.readFile(book!, file),
          back: () => setState(() => preview = null),
        ),
      );
    }
    if (!closed && main && openedChat != null) {
      final id = openedChat!;
      return Listener(
        onPointerDown: (_) => _reset(),
        child: Navigator(
          key: ValueKey(id),
          onGenerateRoute: (_) => MaterialPageRoute<void>(
            builder: (_) => ChatView(
              id: id,
              onBack: () => setState(() => openedChat = null),
            ),
          ),
        ),
      );
    }
    if (closed) return ColoredBox(color: context.rc.bg);
    return Listener(
      onPointerDown: (_) => _reset(),
      child: ColoredBox(
        color: context.rc.bg,
        child: SafeArea(
          child: Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Row(
                  children: [
                    Expanded(
                      child: RLabel(
                        main
                            ? 'Secure Vault'
                            : (account?.name ?? _l('Profile', 'Profil')),
                      ),
                    ),
                    RBtn(
                      text: t('close'),
                      sm: true,
                      kind: RBtnKind.ghost,
                      onTap: _exit,
                    ),
                  ],
                ),
                if (!av.active && (selected != null || setup))
                  RBtn(
                    text: _l('Back', 'Înapoi'),
                    kind: RBtnKind.ghost,
                    onTap: busy
                        ? null
                        : () => setState(
                            () => _select(contact == null ? null : 'inbox'),
                          ),
                  ),
                if (error != null) RHint(error!, color: context.rc.danger),
                if (book == null || setup)
                  ..._pin()
                else if (!main && av.active)
                  ..._callView()
                else if (!main && selected == 'inbox')
                  ..._inbox()
                else if (main && selected == 'manage') ...[
                  RHint(
                    _l(
                      'Hiding removes a chat from the list and suppresses new message alerts. Contacts and calls stay visible. Old notifications and backup copies may remain.',
                      'Ascunderea scoate conversația din listă și oprește alertele de mesaje noi. Contactele și apelurile rămân vizibile. Notificările și copiile anterioare pot rămâne.',
                    ),
                  ),
                  for (final c in api.state.chats)
                    RCard(
                      pad: true,
                      children: [
                        Text(c.type == 'group' ? c.name : _name(c.id)),
                        _button(
                          c.vaultHidden
                              ? _l('Show in chats', 'Afișează în conversații')
                              : _l('Hide in vault', 'Ascunde în seif'),
                          () => api.core.vaultVisibility(
                            book!,
                            c,
                            !c.vaultHidden,
                          ),
                        ),
                      ],
                    ),
                ] else if (selected == 'new')
                  ..._create()
                else if (selected != null)
                  ..._thread()
                else
                  ..._home(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
