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
