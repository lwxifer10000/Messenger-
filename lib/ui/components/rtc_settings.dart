import 'package:material_ui/material_ui.dart';
import '../../simplex/rtc.dart';
import '../../core/messenger_core.dart' show SimplexCalls;
import '../ui_request_state.dart';
import '../../translations.dart';
import '../shared_widgets.dart';
import 'radio_layout.dart';

Future<void> showRtcSettings(
  BuildContext context,
  SimplexCalls rtc,
  String id,
) async {
  final hidden = ui.hideTabs;
  ui.hideTabs = true;
  try {
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierColor: const Color(0x00000000),
      transitionDuration: Duration.zero,
      pageBuilder: (context, _, _) => RtcSettings(
        initial: rtc.options(id),
        apply: (options) => rtc.configure(id, options),
      ),
    );
  } finally {
    ui.hideTabs = hidden;
  }
}

class RtcSettings extends StatefulWidget {
  const RtcSettings({super.key, required this.initial, required this.apply});
  final RtcOptions? initial;
  final Future<void> Function(RtcOptions?) apply;

  @override
  State<RtcSettings> createState() => _RtcSettingsState();
}

class _RtcSettingsState extends State<RtcSettings> {
  late final host = TextEditingController(text: widget.initial?.server);
  late final user = TextEditingController(text: widget.initial?.user);
  late final password = TextEditingController(text: widget.initial?.password);
  late bool turn = widget.initial?.relayOnly ?? false;
  late bool wifiHandover =
      widget.initial?.wifiHandover ?? RtcOptions.defaultWifiHandover;
  bool busy = false;
  String? error;

  @override
  void dispose() {
    host.dispose();
    user.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> save({bool disable = false}) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final settings = disable
          ? null
          : turn
          ? RtcOptions.turn(
              host.text.trim(),
              user.text.trim(),
              password.text,
              wifiHandover: wifiHandover,
            )
          : RtcOptions.direct(wifiHandover: wifiHandover);
      await widget.apply(settings);
      if (mounted) Navigator.of(context).pop();
    } on FormatException {
      if (mounted) setState(() => error = 'rtcInvalid');
    } catch (_) {
      if (mounted) setState(() => error = 'mobileError');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => RadioSheet(
    t('rtcTitle'),
    t('rtcIntro'),
    body: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: gapped([
        RRow(
          children: [
            Expanded(child: RLabel(t('rtcTurn'))),
            RSwitch(
              label: t('rtcTurn'),
              value: turn,
              onChanged: busy
                  ? null
                  : (v) => setState(() {
                      turn = v;
                      error = null;
                    }),
            ),
          ],
        ),
        RHint(t(turn ? 'rtcRelayHint' : 'rtcDirectHint')),
        if (turn) ...[
          RField(
            controller: host,
            enabled: !busy,
            hint: 'turn.example.org:5349',
            keyboardType: TextInputType.url,
            maxLength: 255,
          ),
          RField(
            controller: user,
            enabled: !busy,
            hint: t('rtcUser'),
            maxLength: 256,
          ),
          RField(
            controller: password,
            enabled: !busy,
            hint: t('rtcPassword'),
            obscure: true,
            maxLength: 512,
          ),
        ],
        RRow(
          children: [
            Expanded(child: RLabel(t('rtcWifiHandover'))),
            RSwitch(
              label: t('rtcWifiHandover'),
              value: wifiHandover,
              onChanged: busy ? null : (v) => setState(() => wifiHandover = v),
            ),
          ],
        ),
        RHint(t('rtcWifiHint')),
        if (error != null) RHint(t(error!), color: context.rc.warn),
        RBtn(
          text: t(widget.initial == null ? 'mobileOn' : 'save'),
          block: true,
          onTap: busy ? null : () => save(),
        ),
        if (widget.initial != null)
          RBtn(
            text: t('rtcStop'),
            kind: RBtnKind.danger,
            block: true,
            onTap: busy ? null : () => save(disable: true),
          ),
      ], 12),
    ),
  );
}
