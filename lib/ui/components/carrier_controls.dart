import 'package:material_ui/material_ui.dart';
import '../shared_widgets.dart';

class SimChoice extends StatelessWidget {
  const SimChoice(
    this.name, {
    super.key,
    required this.selected,
    required this.onTap,
  });
  final String name;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    child: IntrinsicWidth(
      child: RBtn(
        text: name,
        sm: true,
        icon: selected ? LucideIcons.check : null,
        kind: selected ? RBtnKind.primary : RBtnKind.ghost,
        onTap: onTap,
      ),
    ),
  );
}

/// Keep a clear gap and full labels when large text needs a second row.
class CarrierActions extends StatelessWidget {
  const CarrierActions({
    super.key,
    required this.cancel,
    required this.confirm,
  });
  final RBtn cancel;
  final RBtn confirm;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
      if (constraints.maxWidth < 320 * scale) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [confirm, const SizedBox(height: 12), cancel],
        );
      }
      return RSheetActions(children: [cancel, confirm]);
    },
  );
}
