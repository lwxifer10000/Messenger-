import 'package:material_ui/material_ui.dart';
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
  final code = TextEditingController();
  bool expanded = false, failed = false;
  @override
  void dispose() {
    code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ro = locale.value == 'ro';
    final issues = widget.mobile.privateIssues(widget.id);
    final selected = widget.mobile.privateRoutes(widget.id);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RBtn(
          sm: true,
          text: ro
              ? 'Rute alternative · experimental'
              : 'Alternative routes · experimental',
          onTap: () => setState(() {
            expanded = !expanded;
            code.clear();
            failed = false;
          }),
        ),
        if (expanded) ...[
          RHint(
            ro
                ? 'Session, Briar și Nostr necesită un conector local de test pe ambele dispozitive. Doar text individual. Conectorul vede metadatele și poate expune IP-ul. Folosește numai codul tău pentru acest contact. Configurația se pierde la repornire sau schimbarea profilului.'
                : 'Session, Briar and Nostr require a local test companion on both devices. Direct text only. The companion sees metadata and can expose your IP. Use only your own code for this contact. Restarting or changing profiles clears this setting.',
          ),
          if (selected == null)
            RField(
              controller: code,
              obscure: true,
              privateInput: true,
              maxLength: 170,
              hint: ro ? 'Cod local' : 'Local code',
            )
          else
            RHint('${ro ? "Configurate" : "Configured"} · $selected'),
          if (issues.isNotEmpty)
            RHint(
              '${ro ? "Recepție indisponibilă" : "Receive check failed"} · $issues',
            ),
          if (failed)
            RHint(
              ro
                  ? 'Verifică acest cod și conexiunea.'
                  : 'Check your code and connection.',
            ),
          RBtn(
            sm: true,
            text: selected == null
                ? (ro ? 'Configurează' : 'Configure')
                : (ro ? 'Deconectează' : 'Disconnect'),
            onTap: () {
              try {
                widget.mobile.setPrivateRoutes(
                  widget.id,
                  selected == null ? code.text : null,
                );
                code.clear();
                setState(() => failed = false);
              } on FormatException {
                setState(() => failed = true);
              } on StateError {
                setState(() => failed = true);
              }
            },
          ),
        ],
      ],
    );
  }
}
