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
  @override
  void dispose() {
    peer.dispose();
    super.dispose();
  }

  Future<void> check({bool listen = false}) async {
    if (busy) return;
    final start = own == null;
    setState(() {
      busy = true;
      verified = null;
    });
    try {
      final result = await widget.mobile.briarProbe(
        widget.id,
        listen: listen,
        own: own,
        peer: start ? null : peer.text.trim(),
      );
      if (!mounted) return;
      own = start ? result : null;
      if (!start) verified = true;
    } catch (_) {
      if (!mounted) return;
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
    final ro = locale.value == 'ro';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RBtn(
          sm: true,
          kind: RBtnKind.ghost,
          text: busy
              ? (ro ? 'Se verifică…' : 'Checking…')
              : own == null
              ? (ro ? 'Test Briar prin Tor' : 'Test Briar over Tor')
              : (ro ? 'Verifică linkul Briar' : 'Check Briar link'),
          onTap: busy ? null : check,
        ),
        if (own != null) ...[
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
        if (verified == true)
          RHint(
            ro
                ? 'Handshake Bramble reușit. Contactul nu a fost adăugat.'
                : 'Bramble handshake succeeded. No contact added.',
          ),
        if (verified == false)
          RHint(
            ro
                ? 'Test nereușit. Verificați Tor și generați un link nou.'
                : 'Test failed. Check Tor and generate a new link.',
          ),
      ],
    );
  }
}
