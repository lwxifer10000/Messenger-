import 'package:material_ui/material_ui.dart';

import '../shared_widgets.dart';

class AppIcon extends StatelessWidget {
  const AppIcon({super.key, this.size = 88});

  static const asset = 'public/icon_android.png';
  final double size;

  @override
  Widget build(BuildContext context) => Image.asset(
    asset,
    width: size,
    height: size,
    fit: BoxFit.contain,
    excludeFromSemantics: true,
  );
}

class ScrollCenter extends StatelessWidget {
  const ScrollCenter({super.key, required this.children, this.background});

  final List<Widget> children;
  final Color? background;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: background ?? context.rc.bg,
    child: LayoutBuilder(
      builder: (context, bc) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: bc.maxHeight),
          child: DefaultTextStyle(
            style: rs(context, RipploText.body),
            textAlign: TextAlign.center,
            child: Padding(
              padding: const EdgeInsets.all(kCenterPad),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: gapped(children, kCenterGap, vertical: true),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class Narrow extends StatelessWidget {
  const Narrow({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 420),
    child: SizedBox(width: double.infinity, child: child),
  );
}

class Nudge extends StatelessWidget {
  const Nudge(this.dy, {super.key, required this.child});

  final double dy;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      Transform.translate(offset: Offset(0, dy), child: child);
}

TextStyle brandH1(BuildContext context) =>
    rs(context, RipploText.h1.copyWith(fontSize: 30));
