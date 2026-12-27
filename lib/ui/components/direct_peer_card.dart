import 'dart:io';
import 'package:material_ui/material_ui.dart';
import '../../core/app_instances.dart' as api;
import '../../routing/direct_peer.dart';
import '../../services/private_clipboard.dart';
import '../../translations.dart';
import '../shared_widgets.dart';
import '../ui_request_state.dart';

class DirectPeerCard extends StatefulWidget {
  const DirectPeerCard(this.id, {super.key});
  final String id;
  @override
  State<DirectPeerCard> createState() => _DirectPeerCardState();
}

class _DirectPeerCardState extends State<DirectPeerCard> {
  final code = TextEditingController();
  List<({InternetAddress ip, bool mobile})> addresses = [];
  bool busy = false;
  @override
  void dispose() {
    code.dispose();
    super.dispose();
  }

  Future<void> run({bool list = false, InternetAddress? host}) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      if (list) {
        addresses = await DirectPeer.endpoints();
        if (addresses.isEmpty) throw StateError('offline');
      } else {
        final ticket = await api.core.pairDirect(
          widget.id,
          host: host,
          token: code.text,
        );
        if (!mounted) return;
        code.clear();
        addresses = [];
        if (ticket.isNotEmpty) {
          try {
            await copySensitive(ticket);
          } catch (_) {
            api.core.disconnectPeer(widget.id);
            rethrow;
          }
          if (mounted) toast(t('peerCopied'));
        }
      }
    } on SocketException {
      if (mounted) toast(t('peerUnreachable'));
    } catch (_) {
      if (mounted) toast(t('peerError'));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final active = api.core.p2pConnected(widget.id);
    final pending = api.core.p2pPending(widget.id);
    return RCard(
      children: [
        if (api.core.canQuic(widget.id) || api.core.quicOpen(widget.id)) ...[
          REntry(
            LucideIcons.wifi,
            api.core.quicReady(widget.id) ? 'Iroh · QUIC ✓' : 'Iroh · QUIC',
            subtitle: RHint(locale.value == 'ro'
                ? 'Test direct pentru text. Amândoi porniți în 60 s. Contactul îți vede adresele IP. Sesiunea durează cel mult 10 minute.'
                : 'Direct text test. Both start within 60 s. Your contact sees your IP addresses. Session limited to 10 minutes.'),
          ),
          RBtn(
            block: true,
            text: api.core.quicOpen(widget.id)
                ? t('peerStop')
                : (locale.value == 'ro' ? 'Pornește Iroh' : 'Start Iroh'),
            onTap: () {
              if (api.core.quicOpen(widget.id)) {
                api.core.stopQuic(widget.id);
              } else {
                api.core.startQuic(widget.id);
              }
            },
          ),
        ],
        if (!api.core.mobile.supported)
          REntry(
            LucideIcons.radioTower,
            t('encryptedRelay'),
            subtitle: RHint(
              t(api.core.relayConnected(widget.id) ? 'relayPaired' : 'relayInfo'),
            ),
          ),
        REntry(
          LucideIcons.wifi,
          t('peerTitle'),
          subtitle: RHint(
            t(
              pending
                  ? 'peerCopied'
                  : active
                  ? 'peerActive'
                  : 'peerHelp',
            ),
          ),
        ),
        if (active || pending)
          RBtn(
            block: true,
            text: t('peerStop'),
            onTap: () => setState(() => api.core.disconnectPeer(widget.id)),
          ),
        if (api.core.canPairDirect(widget.id)) ...[
          RBtn(
            block: true,
            icon: LucideIcons.copy,
            text: t('peerHost'),
            onTap: busy ? null : () => run(list: true),
          ),
          for (final a in addresses)
            REntry(
              LucideIcons.send,
              a.ip.address,
              subtitle: RHint(
                [
                  t(a.mobile ? 'routeMobile' : 'routeWifi'),
                  if (DirectPeer.privateAddress(a.ip))
                    t(a.mobile ? 'peerCarrier' : 'peerLocalOnly'),
                ].join(' · '),
              ),
              onTap: busy ? null : () => run(host: a.ip),
            ),
          RField(
            controller: code,
            privateInput: true,
            label: t('peerPaste'),
            hint: t('peerPaste'),
            maxLength: 512,
          ),
          RBtn(
            block: true,
            text: t('peerJoin'),
            onTap: busy ? null : () => run(),
          ),
        ],
      ],
    );
  }
}
