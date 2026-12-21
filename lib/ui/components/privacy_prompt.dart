import 'package:material_ui/material_ui.dart';
import '../../translations.dart';
import '../shared_widgets.dart';

Future<bool> confirmPrivacy(
  BuildContext context,
  String detail, {
  List<String> details = const [],
}) async =>
    await showGeneralDialog<bool>(
      context: context,
      barrierDismissible: false,
      barrierColor: const Color(0x00000000),
      transitionDuration: Duration.zero,
      pageBuilder: (ctx, _, _) => RSheet(
        label: t('security'),
        onDismiss: () => Navigator.pop(ctx, false),
        children: [
          RSheetTitle(t('security')),
          RSheetText([t(detail), ...details].join('\n\n')),
          RBtn(
            text: t('continue'),
            block: true,
            onTap: () => Navigator.pop(ctx, true),
          ),
          RBtn(
            text: t('cancel'),
            kind: RBtnKind.ghost,
            block: true,
            onTap: () => Navigator.pop(ctx, false),
          ),
        ],
      ),
    ) ??
    false;
