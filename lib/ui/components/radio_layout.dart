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
  Widget build(BuildContext context) => RSheet(
    label: title,
    onDismiss: () => Navigator.pop(context),
    children: [
      RSheetTitle(title),
      RSheetText(description),
      if (body != null) ...[body!, const SizedBox(height: 16)],
      RBtn(
        text: t('close'),
        kind: RBtnKind.ghost,
        onTap: () => Navigator.pop(context),
      ),
    ],
  );
}

/// A chevron is reserved for rows that open another view.
class RadioEntry extends StatelessWidget {
  const RadioEntry(
    this.icon,
    this.label, {
    super.key,
    this.onTap,
    this.subtitle,
    this.trailing,
    this.color,
    this.iconColor,
    this.opens = false,
  });
  final LucideData icon;
  final String label;
  final VoidCallback? onTap;
  final Widget? subtitle;
  final Widget? trailing;
  final Color? color;
  final Color? iconColor;
  final bool opens;

  @override
  Widget build(BuildContext context) => RRow(
    onTap: onTap,
    children: [
      RIconFrame(icon, color: iconColor ?? color),
      Expanded(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            RLabel(label, color: color),
            if (subtitle != null) ...[const SizedBox(height: 3), subtitle!],
          ],
        ),
      ),
      ?trailing,
      if (opens)
        Lucide(LucideIcons.chevronRight, size: 18, color: context.rc.text2),
    ],
  );
}
