import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../simplex/chat.dart' show SxPolicy;
import '../../services/app_updater.dart' show sourceUrl;
import '../../core/app_instances.dart' as api;
import '../../translations.dart';
import '../shared_widgets.dart';
import '../ui_request_state.dart';
import 'radio_layout.dart';

Future<void> enableSimplexRelay(
  BuildContext context, {
  String? contact,
  bool invitation = false,
  bool review = false,
}) async {
  final relay = api.core.mobile;
  if (api.core.internet.radioOnly) {
    toast(t('mobileRadio'));
    return;
  }
  final SxPolicy policy;
  final bool reviewNeeded;
  try {
    policy = await relay.policy();
    reviewNeeded = await relay.needsReview(policy);
  } catch (_) {
    if (context.mounted) toast(t('mobileError'));
    return;
  }
  if (!context.mounted || relay != api.core.mobile) return;
  var reveal = review;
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
              RHint(t('simplexRules')),
              RHint(t('operatorConfirm')),
              RBtn(
                text: t('mobileTerms'),
                kind: RBtnKind.ghost,
                onTap: () => update(() => reveal = !reveal),
              ),
              RBtn(
                text: t('sourceCodeLink'),
                kind: RBtnKind.ghost,
                onTap: () async {
                  await launchUrl(
                    Uri.parse(sourceUrl),
                    mode: LaunchMode.externalApplication,
                  );
                },
              ),
              if (reveal)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: RHint(policy.text),
                ),
              if (!review ||
                  (relay.enabled && reviewNeeded)) ...[
                const SizedBox(height: 12),
                RBtn(
                  text: t(
                    review
                        ? 'simplexRenew'
                        : !reviewNeeded
                        ? 'mobileOn'
                        : 'mobileAgree',
                  ),
                  onTap: () {
                    consent = true;
                    Navigator.of(ctx).pop();
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  } finally {
    ui.hideTabs = false;
  }
  if (consent && context.mounted && relay == api.core.mobile) {
    try {
      if (review) {
        await relay.renewTerms(policy);
      } else {
        await relay.enable(policy, only: contact, invitation: invitation);
      }
    } catch (_) {
      if (context.mounted) toast(t('mobileError'));
    }
  }
}
