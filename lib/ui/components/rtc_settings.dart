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
  late final host = TextEditingController(text: widget.initial?.address);
  late final user = TextEditingController(text: widget.initial?.user);
  late final password = TextEditingController(text: widget.initial?.password);
  late bool turn = widget.initial?.server.isNotEmpty ?? false;
  late bool relayOnly = widget.initial?.server.isNotEmpty == true
      ? widget.initial!.relayOnly
      : true;
  late bool stun = widget.initial?.stun ?? true;
  late bool wifiHandover =
      widget.initial?.wifiHandover ?? RtcOptions.defaultWifiHandover;
  bool busy = false;
  String? error;
  bool checking = false;
  bool? verified;
  bool testingStun = false;
  String? stunResult;

  Future<void> checkStun() async {
    if (busy || !stun || (turn && relayOnly)) return;
    setState(() {
      busy = testingStun = true;
      stunResult = null;
    });
    try {
      final result = await AndroidRtcLink.checkStun();
      if (mounted) setState(() => stunResult = result);
    } finally {
      if (mounted) {
        setState(() {
          busy = testingStun = false;
        });
      }
    }
  }

  @override
  void initState() {
    super.initState();
    for (final field in [host, user, password]) {
      field.addListener(edited);
    }
  }

  void edited() {
    if (mounted && (verified != null || error != null)) {
      setState(() {
        verified = null;
        error = null;
      });
    }
  }

  RtcOptions relayOptions() => RtcOptions.turn(
    host.text.trim(),
    user.text.trim(),
    password.text,
    wifiHandover: wifiHandover,
    stun: stun,
    relayOnly: relayOnly,
  );

  Future<void> checkRelay() async {
    if (busy) return;
    final input = [host.text, user.text, password.text];
    setState(() {
      busy = checking = true;
      verified = null;
      error = null;
    });
    try {
      final ok = await AndroidRtcLink.checkRelay(relayOptions());
      if (mounted &&
          input[0] == host.text &&
          input[1] == user.text &&
          input[2] == password.text) {
        setState(() => verified = ok);
      }
    } on FormatException {
      if (mounted) setState(() => error = 'rtcInvalid');
    } finally {
      if (mounted) {
        setState(() {
          busy = checking = false;
        });
      }
    }
  }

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
          ? relayOptions()
          : RtcOptions.direct(wifiHandover: wifiHandover, stun: stun);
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
        if (!turn || !relayOnly) ...[
          RRow(
            children: [
              Expanded(child: RLabel(t('rtcStun'))),
              RSwitch(
                label: t('rtcStun'),
                value: stun,
                onChanged: busy
                    ? null
                    : (v) => setState(() {
                        stun = v;
                        stunResult = null;
                      }),
              ),
            ],
          ),
          RHint(t('rtcDirectHint')),
          if (stun) ...[
            RBtn(
              text: t(testingStun ? 'rtcStunBusy' : 'rtcStunTest'),
              kind: RBtnKind.ghost,
              block: true,
              onTap: busy ? null : checkStun,
            ),
            if (stunResult != null)
              RHint(
                t(stunResult!),
                color: stunResult == 'rtcStunOk'
                    ? context.rc.ok
                    : context.rc.warn,
              ),
          ],
        ],
        RRow(
          children: [
            Expanded(child: RLabel(t('rtcExternal'))),
            RSwitch(
              label: t('rtcExternal'),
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
        if (turn) ...[
          RHint(t('rtcRelayHint')),
          RRow(
            children: [
              Expanded(child: RLabel(t('rtcTurn'))),
              RSwitch(
                label: t('rtcTurn'),
                value: relayOnly,
                onChanged: busy ? null : (v) => setState(() => relayOnly = v),
              ),
            ],
          ),
          RHint(t('rtcPrivacyHint')),
          RField(
            controller: host,
            enabled: !busy,
            hint: 'turns:turn.example.org:5349',
            keyboardType: TextInputType.url,
            maxLength: 261,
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
          RBtn(
            text: t(checking ? 'rtcChecking' : 'rtcCheck'),
            kind: RBtnKind.ghost,
            block: true,
            onTap: busy ? null : checkRelay,
          ),
          if (verified != null)
            RHint(
              t(verified! ? 'rtcVerified' : 'rtcUnverified'),
              color: verified! ? context.rc.ok : context.rc.warn,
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
