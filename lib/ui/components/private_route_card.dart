import 'dart:async';
import '../../routing/private_routes.dart' show BriarWindow;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import '../../core/messenger_core.dart' show MobileFallback;
import '../../translations.dart';
import '../shared_widgets.dart';

class PrivateRouteCard extends StatefulWidget {
  const PrivateRouteCard(this.mobile, this.id, {super.key});
  final MobileFallback mobile;
  final String id;
  @override
  State<PrivateRouteCard> createState() => _PrivateRouteCardState();
}

class _PrivateRouteCardState extends State<PrivateRouteCard> {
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
    if (mobile.privateTorRequired) {
      if (!mobile.briarTor) {
        return RHint(
          ro
              ? 'Activează Tor Onion pentru Bramble.'
              : 'Enable Tor Onion for Bramble.',
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _PeerCard(
            'briar',
            widget.id,
            mobile,
            selected?.contains('briar') == true,
            mobile.privateIssues(widget.id).contains('briar'),
          ),
          _BriarCheck(mobile, widget.id),
        ],
      );
    }
    final issues = mobile.privateIssues(widget.id);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final name in ['briar', 'session'])
          _PeerCard(
            name,
            widget.id,
            mobile,
            selected?.contains(name) == true,
            issues.contains(name),
          ),
        RBtn(
          sm: true,
          kind: RBtnKind.ghost,
          text: 'Nostr Private Relay · experimental',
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
                ? 'Doar text individual. Releul poate vedea IP-ul și metadatele. Schimbă cheia publică de mai jos printr-un canal verificat. Folosește un releu WSS autorizat de ambele persoane. Configurația se pierde la repornire, cheia rămâne pe telefon.'
                : 'Direct text only. The relay can see your IP and metadata. Exchange the public key below over a verified channel. Use a WSS relay authorized by both parties. Restarting clears the configuration and keeps the key on this phone.',
          ),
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
          if (selected?.contains('nostr') != true && own != null) ...[
            RField(
              controller: relay,
              enabled: !busy,
              hint: 'wss://…',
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
          if (selected?.contains('nostr') == true) ...[
            RHint(ro ? 'Rută configurată · Nostr' : 'Configured route · Nostr'),
            if (issues.isNotEmpty)
              RHint(ro ? 'Recepție indisponibilă' : 'Receive check failed'),
            RBtn(
              sm: true,
              text: ro
                  ? 'Deconectează toate rutele private'
                  : 'Disconnect all private routes',
              onTap: () => mobile.setPrivateRoutes(widget.id, null),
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
  const _PeerCard(this.name, this.id, this.mobile, this.active, this.issue);
  final String name, id;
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
          widget.name,
          own!,
          peer.text.trim().toLowerCase(),
          ip.text.trim(),
          () => mounted && expanded,
        );
      } else {
        own = await widget.mobile.peerKey(widget.id, widget.name);
      }
    } catch (_) {
      error = true;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ro = locale.value == 'ro',
        lan = widget.name == 'briar',
        tor = widget.mobile.briarTor;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RBtn(
          sm: true,
          kind: RBtnKind.ghost,
          text: tor
              ? 'Briar · Bramble Tor · experimental'
              : lan
              ? 'Briar · Bramble LAN · experimental'
              : 'Session · experimental',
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
                : lan
                ? (ro
                      ? 'Numai între două aplicații Messenger în aceeași rețea locală. Introdu IP-ul privat al celuilalt telefon. Activarea deschide un port local.'
                      : 'Only for Messenger peers on the same LAN. Enter the other phone’s private IP. Enabling opens a local port.')
                : (ro
                      ? 'Conectare la serverele de inițializare Session și rutare onion. Primul nod poate vedea IP-ul.'
                      : 'Connects to Session seed servers and uses onion routing. The first hop can see your IP.'),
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
                maxLength: tor
                    ? 186
                    : lan
                    ? 129
                    : 66,
              ),
              if (!lan) ...[
                RHint(
                  ro
                      ? 'Opțional, introdu amprenta verificată sau URL-ul HTTPS al listei semnate urmat de # și cheia Ed25519 verificată a nodului. Serverul vede IP-ul la actualizare. Câmp gol pentru validarea Android.'
                      : 'Optional. Use a verified fingerprint or a signed HTTPS feed URL followed by # and the verified node Ed25519 key. Refresh reveals your IP to the host. Leave blank for Android validation.',
                ),
                RField(
                  controller: ip,
                  enabled: !busy,
                  hint: 'Ed25519:SHA-256 DER / https://…#Ed25519',
                  maxLength: 512,
                ),
              ],
              if (lan && !tor)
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
                  ? 'Deconectează toate rutele private'
                  : 'Disconnect all private routes',
              onTap: () => widget.mobile.setPrivateRoutes(widget.id, null),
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
  const _BriarCheck(this.mobile, this.id);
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
  bool signed = false, sending = false;
  BriarWindow? live;
  String fingerprint = '';
  List<Map> rows = [];
  String? issue;
  int page = 0;
  bool reviewHistory = false;
  Timer? refresh;
  Object? snapshot;
  @override
  void initState() {
    super.initState();
    unawaited(history());
    refresh = Timer.periodic(const Duration(milliseconds: 800), (_) {
      final session = live;
      if (session == null) return;
      if (session.closed) {
        setState(() {
          live = null;
          rows = [];
          fingerprint = '';
        });
        if (!busy) unawaited(history());
        return;
      }
      final state = (
        session,
        session.revision,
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
        if (!session.ready) reviewHistory = false;
        fingerprint = session.author;
        rows = List.of(session.entries);
        if (session.issue != null) {
          issue = session.issue;
        } else if (session.ready) {
          issue = null;
        }
      });
    });
  }

  Future<void> history() async {
    try {
      final window = await widget.mobile.recoverBriar(widget.id);
      if (mounted && window != null && !window.closed) {
        setState(() {
          live = window;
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
    );
    if (!mounted) return;
    setState(() {
      live = session;
      own = null;
      peer.clear();
    });
  }

  Future<void> transmit() async {
    final current = live;
    if (current == null || sending) return;
    setState(() => sending = true);
    try {
      if (await current.send(draft.text) && mounted) {
        draft.clear();
        setState(() {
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
          if (rows.isEmpty)
            RHint(
              ro ? 'Niciun mesaj Briar salvat.' : 'No saved Briar messages.',
            ),
          if (rows.length > (page + 1) * 10)
            RBtn(
              sm: true,
              text: ro ? 'Mai vechi' : 'Older',
              onTap: () => setState(() => page++),
            ),
          for (final row
              in rows.reversed.skip(page * 10).take(10).toList().reversed)
            RHint(
              "${row['out'] == true ? (ro ? 'Eu' : 'Me') : 'Briar'} · ${row['text']}${row['pending'] == true
                  ? (ro ? ' · În așteptare' : ' · Queued')
                  : row['pending'] == false
                  ? ' · BSP ACK'
                  : ''}",
            ),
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
          if ((live!.ready || live!.automatic) && rows.length < 256) ...[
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
              onTap: sending ? null : transmit,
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
                  ? 'Unele mesaje Briar nu au fost importate. Sunt acceptate doar texte fără atașamente sau expirare.'
                  : 'Some Briar messages were skipped. Only plain text without attachments or expiry is supported.',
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
            issue == 'pairing'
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
