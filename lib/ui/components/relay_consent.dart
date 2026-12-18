import 'package:material_ui/material_ui.dart';
import '../../core/app_instances.dart' as api;
import '../../translations.dart';
import '../shared_widgets.dart';
import '../ui_request_state.dart';
import 'radio_layout.dart';

Future<void> enableSimplexRelay(
  BuildContext context, {
  String? contact,
  bool invitation = false,
}) async {
  final relay = api.core.mobile;
  if (api.core.internet.radioOnly) {
    toast(t('mobileRadio'));
    return;
  }
  final policy = await relay.policy();
  if (!context.mounted || relay != api.core.mobile) return;
  var reveal = false;
  var consent = false;
  ui.hideTabs = true;
  try {
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierColor: const Color(0x00000000),
      transitionDuration: Duration.zero,
      pageBuilder: (context, _, _) => RadioSheet(
        t('mobileFallback'),
        t(
          contact == null && !invitation ? 'mobileDisclosure' : 'smpDisclosure',
          {'providers': policy.providers},
        ),
        body: StatefulBuilder(
          builder: (ctx, update) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              RBtn(
                text: t('mobileTerms'),
                kind: RBtnKind.ghost,
                onTap: () => update(() => reveal = !reveal),
              ),
              if (reveal)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: RHint(policy.text),
                ),
              const SizedBox(height: 12),
              RBtn(
                text: t(
                  policy.requiredIds.isEmpty ? 'mobileOn' : 'mobileAgree',
                ),
                onTap: () {
                  consent = true;
                  Navigator.of(ctx).pop();
                },
              ),
            ],
          ),
        ),
      ),
    );
  } finally {
    ui.hideTabs = false;
  }
  if (consent && context.mounted && relay == api.core.mobile) {
    await relay.enable(policy, only: contact, invitation: invitation);
  }
}
