import 'package:material_ui/material_ui.dart';

import '../shared_widgets.dart';

class FracText extends StatelessWidget {
  const FracText(
    this.text,
    this.style, {
    super.key,
    this.dy = 0,
    this.extra = 0,
  });

  final String text;
  final TextStyle style;
  final double dy;
  final double extra;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: extra),
    child: Transform.translate(
      offset: Offset(0, dy),
      child: Text(text, style: style),
    ),
  );
}

class SectionHead extends StatelessWidget implements Margined {
  const SectionHead(this.text, {super.key});

  final String text;

  @override
  double get marginTop => 16;

  @override
  double get marginBottom => 8;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: FracText(
      text.toUpperCase(),
      rs(context, RipploText.section, context.rc.text2).copyWith(
        letterSpacing: SettingsStyle.of(context) ? 0.85 : null,
        fontWeight: SettingsStyle.of(context)
            ? FontWeight.w600
            : RipploText.section.fontWeight,
      ),
      dy: -2,
    ),
  );
}
