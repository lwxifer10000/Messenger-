import 'dart:async';
import '../../util/js_compat.dart' as js;
import '../shared_widgets.dart';
import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'composer_panel.dart';

/// The motion is visual only. Reading history never triggers vibration.
class BuzzMessage extends StatelessWidget {
  const BuzzMessage({
    super.key,
    required this.color,
    required this.stamp,
    required this.meta,
  });
  final Color color;
  final int stamp;
  final Widget meta;

  @override
  Widget build(BuildContext context) {
    final animate =
        !MediaQuery.disableAnimationsOf(context) &&
        (js.now() - stamp).abs() < 5000;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: animate ? 0.0 : 1.0, end: 1.0),
      duration: animate ? const Duration(milliseconds: 1660) : Duration.zero,
      builder: (context, t, child) {
        final phase = t * 3;
        final strength = math.pow(math.sin(phase * math.pi), 2).toDouble();
        final shift = math.sin(phase * math.pi * 8) * strength;
        return CustomPaint(
          painter: _Ripples(t),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Transform.translate(
                offset: Offset(3 * shift, 0),
                child: Transform.rotate(
                  angle: .19 * shift,
                  child: Transform.scale(
                    scale: 1 + .23 * strength,
                    child: ComposerGlyph(ComposerIcon.buzz, color, size: 25),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                'Buzz!',
                style: TextStyle(
                  color: color,
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: FittedBox(fit: BoxFit.scaleDown, child: meta),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _Ripples extends CustomPainter {
  const _Ripples(this.progress);
  final double progress;
  @override
  void paint(Canvas canvas, Size size) {
    final phase = progress * 3;
    final power = math.sin(phase * math.pi).abs();
    final rect = Rect.fromLTRB(-12, -8, size.width + 12, size.height + 8);
    final frame = RRect.fromRectAndRadius(rect, const Radius.circular(20));
    const violet = Color(0xffc394ff);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3;
    if (progress < 1) {
      line.color = violet.withValues(alpha: .68 * power);
      line.maskFilter = const MaskFilter.blur(BlurStyle.normal, 5);
      line.strokeWidth = 4;
      canvas.drawRRect(frame, line);
      line.maskFilter = null;
      line.strokeWidth = 1.4;
      for (var i = 0; i < 2; i++) {
        final f = (phase + i * .5) % 1;
        line.color = violet.withValues(alpha: power * (1 - f) * .85);
        canvas.drawOval(
          Rect.fromCenter(
            center: rect.center,
            width: rect.width * (.72 + f * .42),
            height: rect.height * (1 + f * 1.22),
          ),
          line,
        );
      }
    }
    line.color = violet.withValues(alpha: .54 + .46 * power);
    canvas.drawRRect(frame, line);
  }

  @override
  bool shouldRepaint(_Ripples old) => progress != old.progress;
}

class BuzzButton extends StatefulWidget {
  const BuzzButton({super.key, required this.onTap});
  final VoidCallback onTap;
  @override
  State<BuzzButton> createState() => _BuzzButtonState();
}

class _BuzzButtonState extends State<BuzzButton>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final clock = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );
  Timer? pause;
  bool enabled = false;
  bool visible = true;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    clock.addStatusListener((s) {
      if (s == AnimationStatus.completed && enabled && visible) {
        pause = Timer(const Duration(seconds: 5), play);
      }
    });
  }

  void play() {
    pause?.cancel();
    if (mounted && enabled && visible) clock.forward(from: 0);
  }

  void sync() {
    if (enabled && visible) {
      play();
    } else {
      pause?.cancel();
      clock.reset();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next =
        TickerMode.valuesOf(context).enabled &&
        !MediaQuery.disableAnimationsOf(context);
    if (enabled != next) {
      enabled = next;
      sync();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    visible = state == AppLifecycleState.resumed;
    sync();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    pause?.cancel();
    clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = composerAccent(context.rc);
    final ink = onAccentFor(accent);
    return Pressable(
      label: 'Buzz',
      radius: 24,
      onTap: () {
        play();
        widget.onTap();
      },
      builder: (_, pressed) => SizedBox.square(
        dimension: 48,
        child: Center(
          child: Container(
            width: 44,
            height: 44,
            alignment: Alignment.center,
            decoration: BoxDecoration(shape: BoxShape.circle, color: accent),
            child: AnimatedBuilder(
              animation: clock,
              child: ComposerGlyph(ComposerIcon.buzz, ink, size: 25),
              builder: (_, child) {
                final t = clock.value;
                final strength = math
                    .pow(math.sin(3 * math.pi * t), 2)
                    .toDouble();
                final shake = math.sin(t * math.pi * 16) * strength;
                return Transform.translate(
                  offset: Offset(2.6 * shake, 0),
                  child: Transform.rotate(
                    angle: shake * .17,
                    child: Transform.scale(
                      scale: pressed ? .89 : 1 + .12 * strength,
                      child: child,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
