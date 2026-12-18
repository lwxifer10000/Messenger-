import 'package:material_ui/material_ui.dart';
import '../../translations.dart';
import '../shared_widgets.dart';

/// A sheet body can end in a button, a list, or an empty state.
/// Reserve the gap here so none of those states touches the footer.
class RadioSheet extends StatelessWidget {
  const RadioSheet(this.title, this.description, {super.key, this.body});

  final String title;
  final String description;
  final Widget? body;

  @override
  Widget build(BuildContext context) {
    final icon = switch (title) {
      final name when name == t('raTitle') => LucideIcons.bell,
      final name when name == t('archiveTitle') => LucideIcons.historyClock,
      final name when name == t('radioHealth') => LucideIcons.radioTower,
      final name when name == t('channelsTitle') => LucideIcons.channelSliders,
      final name when name == t('radioChat') || name == t('mobileFallback') =>
        LucideIcons.messageCircle,
      final name when name == t('portraits') => LucideIcons.users,
      _ => LucideIcons.waves,
    };
    final tint = SettingsStyle.tint(context, icon);
    return SettingsStyle(
      child: RSheet(
        label: title,
        onDismiss: () => Navigator.pop(context),
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2, bottom: 10),
            child: Row(
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: tint.withValues(alpha: .14),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Lucide(icon, size: 24, color: tint),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    title,
                    style: rs(
                      context,
                      RipploText.titleLarge.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: RHint(description),
          ),
          if (body != null) ...[body!, const SizedBox(height: 16)],
          RBtn(
            text: t('close'),
            kind: RBtnKind.ghost,
            onTap: () => Navigator.pop(context),
          ),
        ],
      ),
    );
  }
}
