import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/app_state.dart';
import '../../core/messenger_core.dart' show Core;
import '../../translations.dart';
import '../../util/avatar_image_processing.dart';
import '../shared_widgets.dart';
import '../ui_request_state.dart' show toast;
import 'portraits.dart';

Future<void> chooseGroupPicture(
  BuildContext context,
  Core core,
  Chat group,
  String owner,
) async {
  final id = await showGeneralDialog<int>(
    context: context,
    barrierColor: const Color(0x00000000),
    transitionDuration: Duration.zero,
    pageBuilder: (ctx, _, _) => RSheet(
      label: t('groupPicture'),
      onDismiss: () => Navigator.pop(ctx),
      children: [
        RActionHeader(t('groupPicture'), () => Navigator.pop(ctx), t('close')),
        REntry(
          LucideIcons.picture,
          t('changePhoto'),
          onTap: () => Navigator.pop(ctx, -1),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: LayoutBuilder(
            builder: (context, bounds) {
              final columns = bounds.maxWidth >= 256
                  ? 4
                  : bounds.maxWidth >= 180
                  ? 3
                  : 2;
              final diameter =
                  ((bounds.maxWidth - 10 * (columns - 1)) / columns).clamp(
                    48.0,
                    72.0,
                  );
              return Center(
                child: SizedBox(
                  width: diameter * columns + 10 * (columns - 1),
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      for (
                        var i = Portrait.groupStart;
                        i < Portrait.groupStart + Portrait.groupCount;
                        i++
                      )
                        Pressable(
                          label: (locale.value == 'ro'
                              ? Portrait.groupsRo
                              : Portrait.groups)[i - Portrait.groupStart],
                          onTap: () => Navigator.pop(ctx, i),
                          builder: (context, down) => AnimatedScale(
                            duration: motion(context, kMotion),
                            scale: down ? kPressScale : 1,
                            child: CharacterAvatar(
                              i,
                              size: diameter,
                              gallery: true,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        if (group.groupPhoto != null)
          REntry(
            LucideIcons.bin,
            t('removePhoto'),
            color: ctx.rc.danger,
            onTap: () => Navigator.pop(ctx, -2),
          ),
      ],
    ),
  );
  if (id == null || !context.mounted) return;
  String photo = '';
  try {
    if (id == -1) {
      final file = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1024,
        maxHeight: 1024,
      );
      if (file == null) return;
      photo = await makeGroupAvatar(await file.readAsBytes());
    } else if (id >= Portrait.groupStart) {
      photo = await Portrait(id).avatar();
    }
  } catch (_) {
    if (context.mounted) toast(t('err_bad_avatar'));
    return;
  }
  if (!context.mounted ||
      !identical(core.chatOf(group.id), group) ||
      photo == (group.groupPhoto ?? '')) {
    return;
  }
  try {
    await core.moderate(group.id, 'groupPhoto', owner, value: photo);
  } catch (_) {
    if (context.mounted) toast(t('groupPhotoFailed'));
  }
}
