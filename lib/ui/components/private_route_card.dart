import '../../routing/briar_chunks.dart';
import 'dart:convert';
import 'package:flutter/foundation.dart' show compute, Uint8List;
import 'package:image_picker/image_picker.dart';
import '../../util/briar_photo.dart';
import 'chat_document.dart';
import 'dart:async';
import '../../routing/private_routes.dart' show BriarWindow, PrivateRoute;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import '../../core/messenger_core.dart' show MobileFallback;
import '../../translations.dart';
import '../shared_widgets.dart';

class PrivateRouteCard extends StatelessWidget {
  const PrivateRouteCard(this.mobile, this.id, {super.key});
  final MobileFallback mobile;
  final String id;

  @override
  Widget build(BuildContext context) {
    if (mobile.privateTorRequired && !mobile.briarTor) {
      return RHint(
        locale.value == 'ro'
            ? 'Activează Tor Onion pentru Bramble.'
            : 'Enable Tor Onion for Bramble.',
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _PeerCard(
          id,
          mobile,
          mobile.privateRoutes(id)?.contains('briar') == true,
          mobile.privateIssues(id).contains('briar'),
          key: ValueKey((id, mobile.briarTor)),
        ),
        if (!mobile.privateTorRequired)
          _NostrBackupCard(mobile, id, key: ValueKey(id)),
        if (mobile.briarTor) _BriarCheck(mobile, id, key: ValueKey(id)),
      ],
    );
  }
}

class _NostrBackupCard extends StatefulWidget {
  const _NostrBackupCard(this.mobile, this.id, {super.key});
  final MobileFallback mobile;
  final String id;
  @override
  State<_NostrBackupCard> createState() => _NostrBackupCardState();
}

class _NostrBackupCardState extends State<_NostrBackupCard> {
  final relay = TextEditingController(), peer = TextEditingController();
  bool expanded = false,
      busy = false,
      auth = false,
      failed = false,
      copied = false;
  String? own;
  int revision = 0;
  bool get ro => locale.value == 'ro';
  @override
  void dispose() {
    relay.dispose();
    peer.dispose();
    super.dispose();
  }

  Future<void> run(Future<void> Function(bool Function()) action) async {
    if (busy) return;
    final request = ++revision;
    bool valid() => mounted && expanded && revision == request;
    setState(() {
      busy = true;
      failed = false;
    });
    try {
      await action(valid);
    } catch (_) {
      if (valid()) setState(() => failed = true);
    } finally {
      if (valid()) setState(() => busy = false);
    }
  }

  void generate() {
    run((valid) async {
      final key = await widget.mobile.nostrPublicKey(widget.id);
      if (valid()) setState(() => own = key);
    });
  }

  @override
  Widget build(BuildContext context) {
    final mobile = widget.mobile;
    final selected = mobile.privateRoutes(widget.id);
    final pending = mobile.pendingReserve(widget.id);
    final issues = mobile.privateIssues(widget.id);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RBtn(
          sm: true,
          kind: RBtnKind.ghost,
          text: ro ? 'Rezervă SimpleX · Nostr' : 'SimpleX backup · Nostr',
          onTap: () {
            setState(() {
              expanded = !expanded;
              revision++;
              busy = failed = copied = false;
              own = null;
              auth = false;
              relay.clear();
              peer.clear();
            });
            if (expanded) generate();
          },
        ),
        if (expanded) ...[
          RHint(
            ro
                ? 'Implicit, doar text individual când SimpleX nu preia mesajul. Recepția verifică periodic releul. Releul poate vedea IP-ul și metadatele. Schimbă cheia publică de mai jos printr-un canal verificat. Adaugă 1–3 relee WSS autorizate de amândoi, separate prin „;”. Fiecare primește o copie criptată și poate vedea IP-ul. Configurația se păstrează criptat pe telefon și ruta se reia automat la repornire.'
                : 'By default, direct text only when SimpleX cannot take the message. Incoming messages require periodic relay checks. The relay can see your IP and metadata. Exchange the public key below over a verified channel. Enter 1–3 mutually authorized WSS relays separated by “;”. Each receives an encrypted copy and can see your IP. Settings stay encrypted on this phone. The route resumes automatically after restart.',
          ),
          if (selected?.contains('nostr') == true) ...[
            RHint(
              ro
                  ? 'Pentru mesajele text din grupurile comune, activați opțiunea pe ambele telefoane.'
                  : 'For text in shared groups, enable this on both phones.',
            ),
            RBtn(
              sm: true,
              kind: RBtnKind.ghost,
              text: mobile.nostrGroups(widget.id)
                  ? (ro
                        ? 'Dezactivează rezerva pentru grupuri'
                        : 'Disable group fallback')
                  : (ro
                        ? 'Activează rezerva pentru grupuri'
                        : 'Enable group fallback'),
              onTap: busy
                  ? null
                  : () => run(
                      (_) => mobile.setNostrGroups(
                        widget.id,
                        !mobile.nostrGroups(widget.id),
                      ),
                    ),
            ),
          ],
          if (selected?.contains('nostr') == true) ...[
            RHint(
              ro
                  ? 'Fișiere, fotografii, video și voce până la 20 MiB. Activați pe ambele telefoane. Pentru grupuri activați și rezerva de grup. Poate consuma mult trafic pe fiecare releu.'
                  : 'Files, photos, video and voice up to 20 MiB. Enable on both phones. Groups also require group fallback. May use significant data per relay.',
            ),
            RBtn(
              sm: true,
              kind: RBtnKind.ghost,
              text: mobile.nostrMedia(widget.id)
                  ? (ro
                        ? 'Dezactivează fișierele prin Nostr'
                        : 'Disable Nostr files')
                  : (ro
                        ? 'Activează fișierele prin Nostr'
                        : 'Enable Nostr files'),
              onTap: busy
                  ? null
                  : () => run(
                      (_) => mobile.setNostrMedia(
                        widget.id,
                        !mobile.nostrMedia(widget.id),
                      ),
                    ),
            ),
          ],
          if (own != null) ...[
            RHint(own!),
            RBtn(
              sm: true,
              kind: RBtnKind.ghost,
              text: copied
                  ? (ro ? 'Copiat' : 'Copied')
                  : (ro ? 'Copiază cheia publică' : 'Copy public key'),
              onTap: busy
                  ? null
                  : () => run((valid) async {
                      await Clipboard.setData(ClipboardData(text: own!));
                      if (valid()) setState(() => copied = true);
                    }),
            ),
          ] else if (!busy)
            RBtn(sm: true, text: ro ? 'Reîncearcă' : 'Retry', onTap: generate),
          if (!pending &&
              selected?.contains('nostr') != true &&
              own != null) ...[
            RField(
              controller: relay,
              enabled: !busy,
              hint: 'wss://… ; wss://…',
              keyboardType: TextInputType.url,
              maxLength: 512,
            ),
            RField(
              controller: peer,
              enabled: !busy,
              hint: ro
                  ? 'Cheia publică a contactului (hex)'
                  : 'Contact public key (hex)',
              maxLength: 64,
            ),
            RRow(
              children: [
                Expanded(
                  child: RHint(
                    ro
                        ? 'NIP-42 · dezvăluie releului cheia publică'
                        : 'NIP-42 · shares your public key with the relay',
                  ),
                ),
                RSwitch(
                  label: 'NIP-42',
                  value: auth,
                  onChanged: busy
                      ? null
                      : (value) => setState(() => auth = value),
                ),
              ],
            ),
            RBtn(
              sm: true,
              text: ro ? 'Activează ruta' : 'Enable route',
              onTap: busy
                  ? null
                  : () => run(
                      (valid) => mobile.connectNostr(
                        widget.id,
                        own!,
                        relay.text.trim(),
                        peer.text.trim().toLowerCase(),
                        auth,
                        valid,
                      ),
                    ),
            ),
          ],
          if (pending || selected?.contains('nostr') == true) ...[
            RHint(ro ? 'Rută configurată · Nostr' : 'Configured route · Nostr'),
            if (pending || issues.contains('nostr'))
              RHint(ro ? 'Recepție indisponibilă' : 'Receive check failed'),
            RBtn(
              sm: true,
              text: ro ? 'Deconectează Nostr' : 'Disconnect Nostr',
              onTap: () => run(
                (_) => mobile.disconnectRoute(widget.id, PrivateRoute.nostr),
              ),
            ),
          ],
          if (failed)
            RHint(
              ro
                  ? 'Verifică releul, cheile și conexiunea.'
                  : 'Check the relay, keys and connection.',
            ),
        ],
      ],
    );
  }
}

class _PeerCard extends StatefulWidget {
  const _PeerCard(this.id, this.mobile, this.active, this.issue, {super.key});
  final String id;
  final MobileFallback mobile;
  final bool active, issue;
  @override
  State<_PeerCard> createState() => _PeerCardState();
}

class _PeerCardState extends State<_PeerCard> {
  final peer = TextEditingController(), ip = TextEditingController();
  bool busy = false, expanded = false, error = false;
  String? own;
  @override
  void dispose() {
    peer.dispose();
    ip.dispose();
    super.dispose();
  }

  Future<void> run(bool pair) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = false;
    });
    try {
      if (pair) {
        await widget.mobile.connectPeer(
          widget.id,
          own!,
          peer.text.trim().toLowerCase(),
          ip.text.trim(),
          () => mounted && expanded,
        );
      } else {
        own = await widget.mobile.peerKey(widget.id);
      }
    } catch (_) {
      error = true;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ro = locale.value == 'ro', tor = widget.mobile.briarTor;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RBtn(
          sm: true,
          kind: RBtnKind.ghost,
          text: tor
              ? 'Briar · Bramble Tor · experimental'
              : 'Briar · Bramble LAN · experimental',
          onTap: busy
              ? null
              : () {
                  setState(() {
                    expanded = !expanded;
                    own = null;
                    error = false;
                    peer.clear();
                    ip.clear();
                  });
                  if (expanded && !widget.active) run(false);
                },
        ),
        if (expanded) ...[
          RHint(
            tor
                ? (ro
                      ? 'Serviciu Tor temporar între două aplicații Messenger. Schimbați codurile în 5 minute.'
                      : 'Temporary Tor service between Messenger peers. Exchange codes within 5 minutes.')
                : (ro
                      ? 'Numai între două aplicații Messenger în aceeași rețea locală. Introdu IP-ul privat al celuilalt telefon. Activarea deschide un port local.'
                      : 'Only for Messenger peers on the same LAN. Enter the other phone’s private IP. Enabling opens a local port.'),
          ),
          RHint(
            ro
                ? 'Verificați reciproc cheile printr-un canal autentificat. Cheia se păstrează pe telefon. Ruta trebuie reactivată după repornire.'
                : 'Verify keys over an authenticated channel. The key stays on this device. Enable the route again after restart.',
          ),
          if (own != null) ...[
            RHint(own!),
            RBtn(
              sm: true,
              text: ro ? 'Copiază cheia publică' : 'Copy public key',
              onTap: () async {
                try {
                  await Clipboard.setData(ClipboardData(text: own!));
                } catch (_) {
                  if (mounted) setState(() => error = true);
                }
              },
            ),
            if (!widget.active) ...[
              RField(
                controller: peer,
                enabled: !busy,
                hint: ro ? 'Cheia contactului' : 'Peer public key',
                maxLength: tor ? 186 : 129,
              ),
              if (!tor)
                RField(
                  controller: ip,
                  enabled: !busy,
                  hint: ro ? 'IPv4 privat al contactului' : 'Peer private IPv4',
                  maxLength: 15,
                ),
              RBtn(
                sm: true,
                text: ro ? 'Activează ruta' : 'Enable route',
                onTap: busy ? null : () => run(true),
              ),
            ],
          ] else if (!busy && !widget.active)
            RBtn(
              sm: true,
              text: ro ? 'Reîncearcă' : 'Retry',
              onTap: () => run(false),
            ),
          if (widget.active) ...[
            RHint(
              widget.issue
                  ? (ro ? 'Recepție indisponibilă' : 'Receive check failed')
                  : (ro ? 'Rută configurată' : 'Route configured'),
            ),
            RBtn(
              sm: true,
              text: ro
                  ? 'Deconectează ruta Bramble'
                  : 'Disconnect Bramble route',
              onTap: () =>
                  widget.mobile.disconnectRoute(widget.id, PrivateRoute.briar),
            ),
          ],
          if (error)
            RHint(
              ro
                  ? 'Verifică identitatea și datele de asociere.'
                  : 'Check identity and pairing details.',
            ),
        ],
      ],
    );
  }
}

class _BriarCheck extends StatefulWidget {
  const _BriarCheck(this.mobile, this.id, {super.key});
  final MobileFallback mobile;
  final String id;
  @override
  State<_BriarCheck> createState() => _BriarCheckState();
}

class _BriarCheckState extends State<_BriarCheck> {
  final peer = TextEditingController();
  String? own;
  bool busy = false;
  bool? verified;
  final draft = TextEditingController();
  final groupName = TextEditingController(),
      groupNote = TextEditingController();
  bool creating = false, groupError = false, sharedAuthor = false;
  final guests = <BriarWindow>{};
  Future<void> inviteGroup(BriarWindow window) async {
    setState(() => creating = true);
    try {
      groupError = !await window.createGroup(
        groupName.text,
        guests.toList(),
        groupNote.text,
      );
      if (mounted && !groupError) {
        groupName.clear();
        groupNote.clear();
        guests.clear();
      }
    } catch (_) {
      groupError = true;
    } finally {
      if (mounted) setState(() => creating = false);
    }
  }

  bool signed = false, sending = false;
  BriarWindow? live;
  String fingerprint = '';
  List<Map> rows = [];
  String? issue;
  int page = 0;
  int ttl = 0;
  Uint8List? attachment;
  String mime = 'application/octet-stream';
  String? mediaError;
  String transferLabel(Map row, bool ro) {
    final sent = row['out'] == true;
    final done = (row['done'] as List).length;
    final count = (row['pieces'] as List).length;
    final label = done == count
        ? (sent
              ? (ro ? 'Fragmente confirmate' : 'Chunks acknowledged')
              : (ro ? 'Fișier verificat' : 'File verified'))
        : row['paused'] == true
        ? (ro ? 'În pauză' : 'Paused')
        : live?.chunks != true
        ? (ro
              ? 'Așteaptă reconectarea compatibilă'
              : 'Waiting for compatible connection')
        : sent
        ? (ro ? 'Trimitere' : 'Sending')
        : (ro ? 'Primire' : 'Receiving');
    return '$label · ${row['size']} B · $done/$count';
  }

  Future<void> pickBriar(bool photo) async {
    if (sending) return;
    final session = live;
    setState(() {
      sending = true;
      mediaError = null;
    });
    try {
      Uint8List data;
      if (photo) {
        final file = await ImagePicker().pickImage(
          source: ImageSource.gallery,
          requestFullMetadata: false,
        );
        if (file == null) return;
        if (await file.length() > 10485760) throw const FormatException();
        data = await compute(briarPhoto, await file.readAsBytes());
      } else {
        final file = await ChatDocuments.pick();
        if (file == null) return;
        data = file.bytes;
      }
      if (data.isEmpty ||
          data.length >
              (session?.chunks == true ? BriarChunks.limit : briarPartLimit)) {
        throw const FormatException();
      }
      if (mounted && session == live && session?.closed == false) {
        setState(() {
          attachment = data;
          mime = photo ? 'image/jpeg' : 'application/octet-stream';
        });
      }
    } catch (_) {
      if (mounted) setState(() => mediaError = photo ? 'photo' : 'size');
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  Future<void> savePart(Map part) async {
    try {
      final session = live;
      await ChatDocuments.saveBytes(
        context,
        'Briar.bin',
        base64Decode(part['data'] as String),
        current: () =>
            identical(live, session) &&
            session?.closed == false &&
            session!.current(),
      );
    } catch (_) {
      if (mounted) setState(() => mediaError = 'save');
    }
  }

  bool reviewHistory = false;
  Timer? refresh;
  late final AppLifecycleListener _lifecycle;
  bool _visible = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible = TickerMode.valuesOf(context).enabled;
    _scheduleRefresh();
  }

  void _scheduleRefresh() {
    final state = WidgetsBinding.instance.lifecycleState;
    if (!_visible ||
        live == null ||
        (state != null && state != AppLifecycleState.resumed)) {
      refresh?.cancel();
      refresh = null;
      return;
    }
    if (refresh != null) return;
    refresh = Timer.periodic(
      const Duration(milliseconds: 800),
      (_) => _refresh(),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && refresh != null) _refresh();
    });
  }

  Object? snapshot;
  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onStateChange: (_) => _scheduleRefresh());
    unawaited(history());
  }

  void _refresh() {
    final session = live;
    if (session == null) return;
    if (session.closed) {
      setState(() {
        live = null;
        guests.clear();
        groupName.clear();
        groupNote.clear();
        _scheduleRefresh();
        attachment = null;
        ttl = 0;
        rows = [];
        fingerprint = '';
      });
      if (!busy) unawaited(history());
      return;
    }
    final state = (
      session,
      session.revision,
      session.minor,
      session.chunks,
      session.privateGroups,
      session.groupFiles,
      session.authorScope.isEmpty
          ? ''
          : widget.mobile
                .briarInvitees(session)
                .keys
                .map((w) => '${w.slot}/${w.revision}/${w.groupFiles}')
                .join(),
      session.canRelay,
      session.entries.where(session.expired).length,
      session.offersLeft,
      session.unsupported,
      session.ready,
      session.automatic,
      session.connected,
      session.issue,
    );
    if (snapshot == state) return;
    snapshot = state;
    setState(() {
      if (guests.isNotEmpty) {
        guests.retainAll(widget.mobile.briarInvitees(session).keys);
      }
      if (!session.ready) reviewHistory = false;
      fingerprint = session.author;
      rows = session.entries.where((r) => !session.expired(r)).toList();
      if (page * 10 >= rows.length) page = 0;
      if (session.issue != null) {
        issue = session.issue;
      } else if (session.ready) {
        issue = null;
      }
    });
  }

  Future<void> history() async {
    try {
      final window = await widget.mobile.recoverBriar(widget.id);
      if (mounted && window != null && !window.closed) {
        setState(() {
          live = window;
          _scheduleRefresh();
          fingerprint = window.author;
          rows = List.of(window.entries);
          page = 0;
        });
      }
    } catch (_) {
      if (mounted) setState(() => issue = 'failed');
    }
  }

  Future<void> toggle() async {
    final session = live;
    if (session == null || busy) return;
    setState(() => busy = true);
    try {
      if (session.author.isEmpty || (session.connected && !session.automatic)) {
        await session.close();
      } else {
        await session.setAutomatic(!session.automatic);
        await session.tick();
      }
      if (mounted) setState(() => issue = session.issue);
    } catch (_) {
      if (mounted) setState(() => issue = 'failed');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> runLive(bool listen) async {
    final session = await widget.mobile.startBriar(
      widget.id,
      own!,
      peer.text.trim(),
      listen,
      sharedAuthor: sharedAuthor,
    );
    if (!mounted) return;
    setState(() {
      live = session;
      _scheduleRefresh();
      own = null;
      peer.clear();
    });
  }

  Future<void> transmit() async {
    final current = live;
    if (current == null || sending) return;
    setState(() => sending = true);
    try {
      if (await current.send(
            draft.text,
            timer: ttl,
            bytes: attachment,
            type: mime,
          ) &&
          mounted) {
        draft.clear();
        setState(() {
          attachment = null;
          mediaError = null;
          rows = List.of(current.entries);
          page = 0;
        });
      } else if (mounted) {
        setState(() => issue = 'send');
      }
    } catch (_) {
      if (mounted) setState(() => issue = 'send');
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  @override
  void dispose() {
    refresh?.cancel();
    _lifecycle.dispose();
    groupName.dispose();
    groupNote.dispose();
    draft.dispose();
    peer.dispose();
    super.dispose();
  }

  Future<void> check({bool listen = false, bool conversation = false}) async {
    if (busy) return;
    final start = own == null;
    setState(() {
      busy = true;
      verified = null;
      issue = null;
      if (start) signed = conversation;
    });
    try {
      if (signed && !start) {
        await runLive(listen);
        return;
      }
      final result = await widget.mobile.briarProbe(
        widget.id,
        listen: listen,
        own: own,
        peer: start ? null : peer.text.trim(),
      );
      if (!mounted) return;
      own = start ? result : null;
      if (!start) verified = true;
    } catch (e) {
      if (!mounted) return;
      if (signed) issue = e is StateError ? e.message : 'failed';
      verified = false;
      own = null;
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          if (own == null) peer.clear();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final direct = rows.where((row) => row['room'] == null).toList();
    final canPair = live?.automatic != true && live?.connected != true;
    final ro = locale.value == 'ro';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (canPair && own == null) ...[
          RBtn(
            sm: true,
            text: ro
                ? 'Conversație Briar · experimental'
                : 'Briar conversation · experimental',
            onTap: busy ? null : () => check(conversation: true),
          ),
          RBtn(
            sm: true,
            kind: RBtnKind.ghost,
            text: ro ? 'Istoric Briar local' : 'Local Briar history',
            onTap: busy ? null : history,
          ),
        ],
        if (canPair)
          RBtn(
            sm: true,
            kind: RBtnKind.ghost,
            text: busy
                ? (ro ? 'Se verifică…' : 'Checking…')
                : own == null
                ? (ro ? 'Test Briar prin Tor' : 'Test Briar over Tor')
                : signed
                ? (ro ? 'Asociază și conectează' : 'Pair and connect')
                : (ro ? 'Verifică linkul Briar' : 'Check Briar link'),
            onTap: busy ? null : check,
          ),
        if (own != null) ...[
          if (signed)
            RHint(
              ro
                  ? 'Schimbați linkurile pe un canal verificat. La conectare se transmite un pseudonim semnat. Briar poate salva contactul. Identitatea și mesajele Briar se păstrează local. Asocierea compatibilă activează reconectarea automată printr-o adresă onion persistentă. O poți opri aici.'
                  : 'Exchange links over a verified channel. Connecting sends a signed pseudonym. Briar may save the contact. Briar identity and text are saved locally. Compatible pairings enable automatic reconnect over a persistent onion address. Pause it here.',
            )
          else
            RHint(
              ro
                  ? 'Doar test de handshake. Schimbați linkurile Briar printr-un canal verificat și introduceți linkul celuilalt telefon în 5 minute. Nu se adaugă contacte și nu se trimit mesaje.'
                  : 'Handshake test only. Exchange Briar links over a verified channel and enter the other phone’s link within 5 minutes. No contacts are added or messages sent.',
            ),
          if (signed && fingerprint.isEmpty) ...[
            RBtn(
              sm: true,
              kind: sharedAuthor ? RBtnKind.primary : RBtnKind.ghost,
              text: ro
                  ? (sharedAuthor
                        ? '✓ Pseudonim comun pentru grupuri'
                        : 'Folosește pseudonim comun pentru grupuri')
                  : (sharedAuthor
                        ? '✓ Shared group identity'
                        : 'Use shared group identity'),
              onTap: busy
                  ? null
                  : () => setState(() => sharedAuthor = !sharedAuthor),
            ),
            RHint(
              ro
                  ? 'Opțional la asociere. Contactele alese pot recunoaște aceeași identitate Briar.'
                  : 'Optional at pairing. Selected contacts can recognise the same Briar identity.',
            ),
          ],
          RHint(own!),
          RBtn(
            sm: true,
            text: ro ? 'Copiază linkul temporar' : 'Copy temporary link',
            onTap: busy
                ? null
                : () async {
                    try {
                      await Clipboard.setData(ClipboardData(text: own!));
                    } catch (_) {
                      if (mounted) {
                        setState(() {
                          verified = false;
                        });
                      }
                    }
                  },
          ),
          RField(
            controller: peer,
            enabled: !busy,
            hint: 'briar://…',
            maxLength: 61,
          ),
          RHint(
            ro
                ? 'Între două telefoane Messenger, alege Așteaptă pe unul, apoi Verifică pe celălalt după publicarea serviciului Tor. Cu Briar, folosește Verifică după adăugarea linkului temporar pe celălalt telefon.'
                : 'Between Messenger phones, wait on one and check on the other once Tor publishes the service. With Briar, check after adding the temporary link on the other phone.',
          ),
          RBtn(
            sm: true,
            text: ro
                ? 'Așteaptă conexiunea · 90 s'
                : 'Wait for connection · 90 s',
            onTap: busy ? null : () => check(listen: true),
          ),
        ],
        if (fingerprint.isNotEmpty) ...[
          RHint('Briar ID · $fingerprint'),
          if (live != null && !live!.canQueueGroups)
            RHint(
              ro
                  ? 'Contactul nu a activat grupurile și invitațiile Briar.'
                  : 'This contact has not enabled Briar groups and invitations.',
            ),
          if (live != null &&
              live!.canQueueGroups &&
              (live!.automatic || live!.ready)) ...[
            if (live!.authorScope.isNotEmpty) ...[
              RHint(
                ro
                    ? 'Invită și alte contacte asociate cu același pseudonim. Participanții vor vedea pseudonimele și mesajele grupului.'
                    : 'Invite other contacts paired with this identity. Members can see group aliases and posts.',
              ),
              for (final person in widget.mobile.briarInvitees(live!).entries)
                RBtn(
                  sm: true,
                  kind: guests.contains(person.key)
                      ? RBtnKind.primary
                      : RBtnKind.ghost,
                  text:
                      "${guests.contains(person.key) ? '✓ ' : ''}${person.value} · ${person.key.author.substring(0, 8)}",
                  onTap:
                      creating ||
                          (!guests.contains(person.key) && guests.length >= 3)
                      ? null
                      : () => setState(() {
                          if (!guests.remove(person.key) && guests.length < 3) {
                            guests.add(person.key);
                          }
                        }),
                ),
            ],
            RField(
              controller: groupName,
              enabled: !creating,
              privateInput: true,
              hint: ro ? 'Nume grup Briar' : 'Briar group name',
              maxLength: 100,
            ),
            RField(
              controller: groupNote,
              enabled: !creating,
              privateInput: true,
              hint: ro
                  ? 'Mesaj pentru invitați (opțional)'
                  : 'Invitation message (optional)',
              maxLength: 1000,
            ),
            RBtn(
              sm: true,
              text: guests.isNotEmpty
                  ? (ro
                        ? 'Invită ${guests.length + 1} contacte'
                        : 'Invite ${guests.length + 1} contacts')
                  : ro
                  ? 'Creează grup și invită acest contact'
                  : 'Create group and invite this contact',
              onTap: creating ? null : () => inviteGroup(live!),
            ),
            if (groupError)
              RHint(
                ro
                    ? 'Verifică invitațiile înainte de a reîncerca. Numele permite maximum 100 de octeți.'
                    : 'Check invitations before retrying. Group names allow up to 100 bytes.',
              ),
          ],
          if (live != null)
            for (final invite in rows.where((r) => r['kind'] == 'invite'))
              _BriarRoom(
                key: ValueKey(invite['room']),
                window: live!,
                invite: invite,
                ro: ro,
              ),
          if (direct.isEmpty)
            RHint(
              ro ? 'Niciun mesaj Briar salvat.' : 'No saved Briar messages.',
            ),
          if (direct.length > (page + 1) * 10)
            RBtn(
              sm: true,
              text: ro ? 'Mai vechi' : 'Older',
              onTap: () => setState(() => page++),
            ),
          for (final row
              in direct.reversed
                  .skip(page * 10)
                  .take(10)
                  .toList()
                  .reversed) ...[
            if (row['file'] != null) ...[
              RHint(transferLabel(row, ro)),
              if (live != null &&
                  row['out'] == true &&
                  row['done'].length != row['pieces'].length)
                RBtn(
                  sm: true,
                  kind: RBtnKind.ghost,
                  text: row['paused'] == true
                      ? (ro ? 'Reia transferul' : 'Resume transfer')
                      : (ro ? 'Pauză' : 'Pause'),
                  onTap: () async {
                    try {
                      await live?.pauseFile(
                        row['file'] as String,
                        row['paused'] != true,
                      );
                    } catch (_) {
                      if (mounted) setState(() => mediaError = 'save');
                    }
                  },
                ),
              if (row['done'].length == row['pieces'].length)
                RBtn(
                  sm: true,
                  kind: RBtnKind.ghost,
                  text: ro
                      ? 'Salvează fișierul verificat'
                      : 'Save verified file',
                  onTap: () async {
                    try {
                      final session = live;
                      await ChatDocuments.saveBytes(
                        context,
                        'Briar.bin',
                        BriarChunks.assemble(row),
                        current: () =>
                            identical(live, session) &&
                            session?.closed == false &&
                            session!.current(),
                      );
                    } catch (_) {
                      if (mounted) setState(() => mediaError = 'save');
                    }
                  },
                ),
            ],
            if (row['timer'] is int)
              RHint(
                row['expires'] is int
                    ? (ro
                          ? 'Expiră la ${DateTime.fromMillisecondsSinceEpoch(row['expires'] as int)}'
                          : 'Expires at ${DateTime.fromMillisecondsSinceEpoch(row['expires'] as int)}')
                    : (ro
                          ? 'Temporar · după confirmare'
                          : 'Temporary · after acknowledgement'),
              ),
            if (row['file'] == null)
              RHint(
                "${row['out'] == true ? (ro ? 'Eu' : 'Me') : 'Briar'} · ${row['text']}${row['pending'] == true
                    ? (ro ? ' · În așteptare' : ' · Queued')
                    : row['pending'] == false
                    ? ' · BSP ACK'
                    : ''}",
              ),
            for (final part in (row['parts'] as List? ?? []).cast<Map>()) ...[
              if (const {'image/png', 'image/jpeg'}.contains(part['type']))
                _BriarPhoto(part['data'] as String)
              else
                RHint(
                  '${part['type']} · ${base64Decode(part['data'] as String).length} B',
                ),
              if (row['timer'] == null)
                RBtn(
                  sm: true,
                  kind: RBtnKind.ghost,
                  text: ro ? 'Salvează fișierul binar' : 'Save binary file',
                  onTap: () => savePart(part),
                ),
            ],
          ],
          if (page > 0)
            RBtn(
              sm: true,
              text: ro ? 'Mai noi' : 'Newer',
              onTap: () => setState(() => page--),
            ),
        ],
        if (live != null && own == null) ...[
          if (live!.automatic)
            RHint(
              live!.ready
                  ? (ro ? 'Conectat prin Tor' : 'Connected via Tor')
                  : (ro
                        ? 'Offline · sincronizare automată la reconectare'
                        : 'Offline · automatic sync on reconnect'),
            ),
          if (live!.canRelay)
            RHint(
              ro
                  ? 'Briar este disponibil ca rută de rezervă pentru textele din chatul Messenger.'
                  : 'Briar is available as a fallback for texts in your Messenger chat.',
            ),
          if (mediaError != null)
            RHint(
              mediaError == 'size' && live!.chunks
                  ? (ro
                        ? 'Fișierul trebuie să aibă între 1 octet și 1 MiB.'
                        : 'Choose a file of 1 byte to 1 MiB.')
                  : mediaError == 'size'
                  ? (ro
                        ? 'Fișierul trebuie să aibă între 1 și 32.668 octeți.'
                        : 'Choose a file of 1 to 32,668 bytes.')
                  : mediaError == 'photo'
                  ? (ro
                        ? 'Alege o fotografie JPEG sau PNG de maximum 10 MiB.'
                        : 'Choose a JPEG or PNG up to 10 MiB.')
                  : (ro ? 'Salvarea a eșuat.' : 'Could not save.'),
            ),
          if ((live!.ready || live!.automatic) && rows.length < 256) ...[
            if (live!.minor >= 1)
              Wrap(
                spacing: 6,
                children: [
                  RBtn(
                    sm: true,
                    kind: RBtnKind.ghost,
                    text: ro ? 'Foto redusă' : 'Reduced photo',
                    onTap: sending ? null : () => pickBriar(true),
                  ),
                  RBtn(
                    sm: true,
                    kind: RBtnKind.ghost,
                    text: live!.chunks
                        ? (ro ? 'Fișier · 1 MiB' : 'File · 1 MiB')
                        : (ro ? 'Fișier mic' : 'Small file'),
                    onTap: sending ? null : () => pickBriar(false),
                  ),
                ],
              ),
            if ((attachment?.length ?? 0) > briarPartLimit)
              RHint(
                ro
                    ? 'Transfer fragmentat între aplicații Messenger. Trimite separat, fără text sau expirare.'
                    : 'Chunked transfer between Messenger apps. Send separately without text or expiry.',
              ),
            if (attachment != null) ...[
              if (mime == 'image/jpeg') _BriarPhoto(base64Encode(attachment!)),
              RBtn(
                sm: true,
                kind: RBtnKind.ghost,
                text: '${attachment!.length} B · ${ro ? "Elimină" : "Remove"}',
                onTap: sending ? null : () => setState(() => attachment = null),
              ),
            ],
            if (live!.minor >= 3 || ttl > 0) ...[
              RHint(
                ro
                    ? 'Expirare locală după primire sau confirmare. Copiile externe pot rămâne.'
                    : 'Local expiry after receipt or acknowledgement. External copies may remain.',
              ),
              Wrap(
                spacing: 4,
                children: [
                  for (final n in [0, 60000, 3600000, 86400000])
                    RBtn(
                      sm: true,
                      kind: n == ttl ? RBtnKind.primary : RBtnKind.ghost,
                      text: n == 0
                          ? (ro ? 'Fără' : 'Off')
                          : n == 60000
                          ? '1 min'
                          : n == 3600000
                          ? '1 h'
                          : '24 h',
                      onTap: sending ? null : () => setState(() => ttl = n),
                    ),
                ],
              ),
            ],
            RField(
              controller: draft,
              enabled: !sending,
              privateInput: true,
              hint: ro ? 'Mesaj Briar' : 'Briar message',
              maxLength: 2000,
            ),
            RBtn(
              sm: true,
              text: ro ? 'Trimite prin Briar' : 'Send over Briar',
              onTap:
                  sending ||
                      ((attachment?.length ?? 0) > briarPartLimit &&
                          (ttl != 0 || !live!.chunks))
                  ? null
                  : transmit,
            ),
          ] else if (!canPair || rows.length >= 256)
            RHint(
              rows.length >= 256
                  ? (ro
                        ? 'Limita locală de 256 mesaje a fost atinsă.'
                        : 'Local limit of 256 messages reached.')
                  : (ro
                        ? 'Conectare și negociere Briar…'
                        : 'Connecting and negotiating Briar…'),
            ),
          if (live!.unsupported)
            RHint(
              ro
                  ? 'Unele mesaje Briar nu au fost importate. Verifică formatul și limitele atașamentelor.'
                  : 'Some Briar messages were skipped. Check attachment formats and limits.',
            ),
          if (live!.ready && live!.shareable > 0) ...[
            if (live!.offersLeft > 0)
              RHint(
                ro
                    ? 'Mesaje în curs de sincronizare · ${live!.offersLeft}'
                    : 'Messages syncing · ${live!.offersLeft}',
              )
            else if (reviewHistory) ...[
              RHint(
                ro
                    ? 'Oferă din nou contactului ${live!.shareable} texte Briar trimise și confirmate. Acesta poate recupera inclusiv mesaje șterse pe telefonul său.'
                    : 'Offer ${live!.shareable} acknowledged Briar texts to this contact again. They may restore messages they deleted.',
              ),
              RBtn(
                sm: true,
                text: ro ? 'Confirmă resincronizarea' : 'Confirm resync',
                onTap: () {
                  try {
                    live!.offerHistory();
                  } on StateError {
                    issue = 'failed';
                  }
                  setState(() => reviewHistory = false);
                },
              ),
              RBtn(
                sm: true,
                kind: RBtnKind.ghost,
                text: ro ? 'Anulează' : 'Cancel',
                onTap: () => setState(() => reviewHistory = false),
              ),
            ] else
              RBtn(
                sm: true,
                kind: RBtnKind.ghost,
                text: ro ? 'Resincronizează textele mele' : 'Resync my texts',
                onTap: () => setState(() => reviewHistory = true),
              ),
          ],
          RBtn(
            sm: true,
            kind: RBtnKind.ghost,
            text: canPair
                ? (ro ? 'Reia sincronizarea' : 'Resume sync')
                : (ro ? 'Oprește sincronizarea' : 'Pause sync'),
            onTap: busy ? null : toggle,
          ),
        ],
        if (issue != null)
          RHint(
            issue == 'handover'
                ? (ro
                      ? 'Rețeaua s-a schimbat. După reconectarea la Tor, generați linkuri noi pentru asocierea Briar.'
                      : 'Network changed. Once Tor reconnects, generate new links for Briar pairing.')
                : issue == 'pairing'
                ? (ro
                      ? 'Istoric disponibil. Refaceți asocierea Briar pentru reconectare.'
                      : 'History available. Pair again to resume Briar.')
                : issue == 'identity'
                ? (ro
                      ? 'Identitatea Briar s-a schimbat. Sincronizare oprită.'
                      : 'Briar identity changed. Sync stopped.')
                : (ro
                      ? 'Operațiunea Briar nu s-a încheiat. Verifică istoricul înainte de retrimitere.'
                      : 'Briar operation incomplete. Check history before retrying.'),
          ),
        if (verified == true)
          RHint(
            ro
                ? 'Handshake Bramble reușit. Contactul nu a fost adăugat.'
                : 'Bramble handshake succeeded. No contact added.',
          ),
        if (verified == false && issue == null)
          RHint(
            ro
                ? 'Test nereușit. Verificați Tor și generați un link nou.'
                : 'Test failed. Check Tor and generate a new link.',
          ),
      ],
    );
  }
}

class _BriarPhoto extends StatefulWidget {
  const _BriarPhoto(this.encoded);
  final String encoded;
  @override
  State<_BriarPhoto> createState() => _BriarPhotoState();
}

class _BriarPhotoState extends State<_BriarPhoto> {
  MemoryImage? photo;
  void load() {
    try {
      final bytes = base64Decode(widget.encoded);
      if (briarPreviewAllowed(bytes)) {
        photo = MemoryImage(bytes);
      }
    } on FormatException {
      photo = null;
    }
  }

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void didUpdateWidget(_BriarPhoto old) {
    super.didUpdateWidget(old);
    if (old.encoded != widget.encoded) {
      photo?.evict();
      photo = null;
      load();
    }
  }

  @override
  void dispose() {
    photo?.evict();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => photo == null
      ? const RHint('—')
      : Image(
          image: photo!,
          height: 160,
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) => const RHint('—'),
        );
}

class _BriarRoom extends StatefulWidget {
  const _BriarRoom({
    super.key,
    required this.window,
    required this.invite,
    required this.ro,
  });
  final BriarWindow window;
  final Map invite;
  final bool ro;
  @override
  State<_BriarRoom> createState() => _BriarRoomState();
}

class _BriarRoomState extends State<_BriarRoom> {
  final draft = TextEditingController();
  bool open = false, busy = false, error = false;
  String get room => widget.invite['room'] as String;
  String? replyTo;
  @override
  void didUpdateWidget(covariant _BriarRoom oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.window != oldWidget.window) {
      replyTo = null;
      draft.clear();
    }
  }

  @override
  void dispose() {
    draft.dispose();
    super.dispose();
  }

  Future<void> transfer([BriarGroupFile? file]) async {
    if (busy) return;
    final session = widget.window;
    setState(() {
      busy = true;
      error = false;
    });
    bool current() =>
        mounted &&
        widget.window == session &&
        !session.closed &&
        session.current();
    try {
      if (file == null) {
        final picked = await ChatDocuments.pick();
        if (picked != null && current()) {
          error = !await session.groupFile(
            room,
            picked.bytes,
            name: picked.name,
          );
        }
      } else if (current()) {
        await ChatDocuments.saveBytes(
          context,
          file.filename,
          file.bytes(),
          current: current,
        );
      }
    } catch (_) {
      error = true;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> act(String kind) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = false;
    });
    try {
      final ok = await widget.window.groupAction(
        room,
        kind,
        draft.text,
        kind == 'post' ? replyTo : null,
      );
      if (!mounted) return;
      if (ok && kind == 'post') {
        draft.clear();
        replyTo = null;
      }
      error = !ok;
    } catch (_) {
      error = true;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.window, ro = widget.ro;
    final people = w.participants(room);
    final editor = people[w.editor(room)];
    final posts = w.entries
        .where((e) => e['room'] == room && e['kind'] == 'post')
        .toList();
    final index = {
      for (final e in posts)
        if (e['mid'] is String) e['mid']: e,
    };
    String author(Map e) =>
        e['out'] == true && (e['forward'] != true || e['creatorPost'] == true)
        ? (ro ? 'Eu' : 'Me')
        : e['event']['name'] as String;
    Widget quote(Map e) => Text(
      "↳ ${author(e)} · ${e['text']}",
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
    final joined = w.entries.any(
      (e) =>
          e['room'] == room &&
          e['kind'] == 'joinLocal' &&
          e['pending'] == false,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RBtn(
          sm: true,
          kind: RBtnKind.ghost,
          text:
              "${ro ? 'Grup Briar' : 'Briar group'} · ${widget.invite['event']?['name'] ?? widget.invite['text']}",
          onTap: () => setState(() => open = !open),
        ),
        if (open) ...[
          if ((widget.invite['event']?['note'] ?? widget.invite['note'])
              case final String note)
            RHint(
              "${ro ? 'Mesajul invitației' : 'Invitation message'} · $note",
            ),
          for (final member in people.entries)
            RHint(
              "${member.value} · ${!member.key.roomOpen(room)
                  ? (ro ? 'închis' : 'closed')
                  : member.key.hasRoomEvent(room, 'accept')
                  ? (ro ? 'acceptat' : 'accepted')
                  : (ro ? 'invitat' : 'invited')}${member.key.groupFiles ? ' · 📎' : ''}",
            ),
          if (!w.roomOpen(room))
            RHint(
              ro
                  ? 'Grup închis sau invitație refuzată'
                  : 'Group closed or invitation declined',
            )
          else if (!w.canQueueGroups)
            RHint(ro ? 'Grup indisponibil' : 'Group unavailable')
          else if (w.roomCreator(room) && !w.hasRoomEvent(room, 'accept'))
            RHint(
              ro
                  ? 'Se așteaptă acceptarea invitației'
                  : 'Waiting for invitation acceptance',
            )
          else if (!w.hasRoomEvent(room, 'accept')) ...[
            RHint(
              ro
                  ? 'Invitație semnată de contact. Participanții vor vedea pseudonimul tău Briar.'
                  : 'Signed invitation from this contact. Members will see your Briar pseudonym.',
            ),
            Wrap(
              children: [
                RBtn(
                  sm: true,
                  text: ro ? 'Acceptă' : 'Accept',
                  onTap: busy ? null : () => act('accept'),
                ),
                RBtn(
                  sm: true,
                  kind: RBtnKind.ghost,
                  text: ro ? 'Refuză' : 'Decline',
                  onTap: busy ? null : () => act('decline'),
                ),
              ],
            ),
          ] else if (!joined)
            RHint(
              ro
                  ? 'Se așteaptă confirmarea aderării'
                  : 'Waiting for membership confirmation',
            ),
          for (final e in posts)
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (index[e['parent'] ?? e['event']?['parent']]
                          case final Map target)
                        quote(target),
                      RHint(
                        "${author(e)} · ${e['text']}${e['cancelled'] == true
                            ? (ro ? ' · neconfirmat' : ' · unconfirmed')
                            : e['pending'] == true
                            ? ' …'
                            : ''}",
                      ),
                    ],
                  ),
                ),
                if (joined &&
                    w.primary(room) &&
                    w.canQueueGroups &&
                    w.roomOpen(room) &&
                    e['mid'] is String &&
                    e['pending'] != true &&
                    e['cancelled'] != true)
                  RIconBtn(
                    icon: LucideIcons.reply,
                    label: ro ? 'Răspunde' : 'Reply',
                    onTap: busy
                        ? null
                        : () => setState(() => replyTo = e['mid'] as String),
                  ),
              ],
            ),
          for (final file in BriarGroupFile.collect(w.entries, room)) ...[
            RHint(
              "${file.author.isEmpty ? (ro ? 'Eu' : 'Me') : file.author} · ${file.filename} · ${file.size} B · ${file.confirmed}/${BriarChunks.count(file.size)}${file.cancelled ? ' ×' : ''}",
            ),
            if (file.complete)
              RBtn(
                sm: true,
                kind: RBtnKind.ghost,
                text: ro ? 'Salvează fișierul' : 'Save file',
                onTap: busy ? null : () => transfer(file),
              ),
          ],
          if (joined &&
              w.canQueueGroups &&
              w.roomOpen(room) &&
              !w.primary(room))
            RHint(
              ro
                  ? 'Scrie din panoul Briar · ${editor ?? ''}'
                  : 'Write from the Briar panel · ${editor ?? ''}',
            ),
          if (joined && w.canQueueGroups && w.roomOpen(room) && w.groupFiles)
            RBtn(
              sm: true,
              kind: RBtnKind.ghost,
              text: ro
                  ? 'Fișier · doar Messenger · max. 1 MiB'
                  : 'File · Messenger only · max 1 MiB',
              onTap: busy ? null : () => transfer(),
            ),
          if (joined &&
              w.canQueueGroups &&
              w.roomOpen(room) &&
              w.primary(room)) ...[
            if (index[replyTo] case final Map target)
              Row(
                children: [
                  Expanded(child: quote(target)),
                  RIconBtn(
                    icon: LucideIcons.x,
                    label: ro ? 'Anulează răspunsul' : 'Cancel reply',
                    onTap: busy ? null : () => setState(() => replyTo = null),
                  ),
                ],
              ),
            RField(
              controller: draft,
              enabled: !busy,
              privateInput: true,
              hint: ro ? 'Mesaj în grup' : 'Group message',
              maxLength: 2000,
            ),
            RBtn(
              sm: true,
              text: ro ? 'Trimite în grup' : 'Send to group',
              onTap: busy ? null : () => act('post'),
            ),
          ],
          if (joined && w.canQueueGroups && w.roomOpen(room)) ...[
            RBtn(
              sm: true,
              kind: RBtnKind.ghost,
              text: people.isEmpty
                  ? (ro ? 'Părăsește grupul' : 'Leave group')
                  : (ro
                        ? 'Închide grupul pentru acest contact'
                        : 'Close group for this contact'),
              onTap: busy || !w.canLeave(room) ? null : () => act('closed'),
            ),
          ],
          if (error)
            RHint(
              ro ? 'Acțiunea nu a fost salvată.' : 'Action could not be saved.',
            ),
        ],
      ],
    );
  }
}
