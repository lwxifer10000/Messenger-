import 'package:material_ui/material_ui.dart';

import '../../translations.dart';
import '../shared_widgets.dart';
import 'app_icon.dart';

class LockOverlay extends StatelessWidget {
  const LockOverlay({
    super.key,
    this.onUnlock,
    this.onPin,
    this.busy = false,
    this.needsScreenLock = false,
  });

  final VoidCallback? onUnlock;
  final VoidCallback? onPin;
  final bool busy;
  final bool needsScreenLock;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: locale,
    builder: (context, _) {
      final c = context.rc;
      final label = t(needsScreenLock ? 'screenLockRequired' : 'locked');
      return Semantics(
        container: true,
        scopesRoute: true,
        explicitChildNodes: true,
        namesRoute: true,
        label: label,
        // Keep the entire chat covered, including the system bar insets.
        child: ColoredBox(
          color: c.bg,
          child: SafeArea(
            child: LayoutBuilder(
              builder: (context, bounds) {
                // BiometricPrompt belongs to Android. Keep our identity and
                // status near the top even when the prompt changes height.
                final short = bounds.maxHeight < 500;
                final large = MediaQuery.textScalerOf(context).scale(16) > 21;
                final compact = short || large || bounds.maxHeight < 670;
                final icon = AppIcon(
                  size: short
                      ? 50
                      : compact
                      ? 64
                      : 86,
                );
                final message = Text(
                  label,
                  textAlign: TextAlign.center,
                  style: rs(
                    context,
                    compact ? RipploText.titleMedium : RipploText.body,
                    compact ? c.text : c.text2,
                  ),
                );
                return SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(
                    20,
                    short
                        ? 12
                        : (bounds.maxHeight * (compact ? .055 : .085)).clamp(
                            18.0,
                            96.0,
                          ),
                    20,
                    24,
                  ),
                  child: Column(
                    children: [
                      if (short && bounds.maxWidth >= 450)
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            icon,
                            const SizedBox(width: 16),
                            Flexible(child: message),
                          ],
                        )
                      else ...[
                        icon,
                        SizedBox(height: compact ? 10 : 16),
                        if (!compact) ...[
                          Text('Messenger', style: brandH1(context)),
                          const SizedBox(height: 6),
                        ],
                        message,
                      ],
                      if (!busy) ...[
                        SizedBox(height: short ? 16 : 26),
                        ConstrainedBox(
                          constraints: const BoxConstraints(minWidth: 200),
                          child: IntrinsicWidth(
                            child: RBtn(
                              icon: LucideIcons.lock,
                              iconStroke: 1.75,
                              text: t('unlock'),
                              onTap: onUnlock,
                            ),
                          ),
                        ),
                        if (onPin != null)
                          RBtn(text: 'PIN', kind: RBtnKind.ghost, onTap: onPin),
                      ],
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      );
    },
  );
}
