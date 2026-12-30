import 'dart:async' show unawaited;

import 'package:material_ui/material_ui.dart';

import '../../core/call_manager.dart' show CallAudioOutputs;
import '../../translations.dart' show locale, t;
import '../shared_widgets.dart';
import '../ui_request_state.dart' show toast;

part 'signal_call_paths.dart';

// The app shell paints calls beside its Navigator. Keep the picker inside
// that call's protected surface, never on a conversation's navigation stack.
class CallOutputPicker extends StatefulWidget {
  const CallOutputPicker({super.key});

  @override
  State<CallOutputPicker> createState() => CallOutputPickerState();
}

// A session can survive several openings (for example after leaving PiP).
// Bind every pending result and gesture to one specific opening.
class _OutputRequest {
  _OutputRequest(this.audio, this.changes, this.allowed);

  final CallAudioOutputs audio;
  final Listenable changes;
  final bool Function() allowed;
  bool reading = false, dirty = false, selecting = false;
  bool get valid => allowed() && audio.current;
}

class CallOutputPickerState extends State<CallOutputPicker> {
  _OutputRequest? _request;
  AppLifecycleListener? _life;
  List<({int id, String kind, bool active})> _options = const [];

  void _detach() {
    _request?.changes.removeListener(_check);
    _request?.audio.outputChanges?.removeListener(_outputsChanged);
    _life?.dispose();
    _life = null;
    _request = null;
    _options = const [];
  }

  void _check() {
    final request = _request;
    if (request != null && !request.valid) _close(request);
  }

  void _close(_OutputRequest request) {
    if (mounted && identical(_request, request)) setState(_detach);
  }

  @override
  void dispose() {
    _detach();
    super.dispose();
  }

  Future<void> open(CallAudioOutputs audio, Listenable changes, bool Function() allowed) async {
    if (!mounted || _request != null || !allowed() ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    if (!audio.current) {
      toast(t('callRouteError'));
      return;
    }
    final request = _OutputRequest(audio, changes, allowed);
    _request = request;
    changes.addListener(_check);
    audio.outputChanges?.addListener(_outputsChanged);
    _life = AppLifecycleListener(onStateChange: (state) {
      if (state != AppLifecycleState.resumed) _close(request);
    });
    await _readOutputs(request);
  }

  void _outputsChanged() {
    final request = _request;
    if (request == null || request.selecting) return;
    if (!request.valid) {
      _close(request);
    } else if (request.reading) {
      // A single handoff can trigger several callbacks. Discard the
      // in-flight snapshot and read the final device list once.
      request.dirty = true;
    } else {
      unawaited(_readOutputs(request));
    }
  }

  Future<void> _readOutputs(_OutputRequest request) async {
    request.reading = true;
    do {
      request.dirty = false;
      final options = await request.audio.devices();
      if (!identical(_request, request)) return;
      if (!request.valid) {
        _close(request);
        return;
      }
      if (request.dirty) continue;
      if (options.isEmpty) {
        toast(t('callRouteError'));
        _close(request);
        return;
      }
      request.reading = false;
      setState(() => _options = options);
    } while (request.dirty);
  }

  Future<void> _select(_OutputRequest request, int id, Object snapshot) async {
    if (!identical(_request, request) || !identical(snapshot, _options) ||
        request.reading || request.selecting || !request.valid) {
      return;
    }
    request.selecting = true;
    // Consume this tap before yielding. The Android request owns the slot
    // until it returns, unless this call ends or the app is hidden.
    setState(() => _options = const []);
    final ok = await request.audio.select(id);
    if (!identical(_request, request)) return;
    if (!ok && request.valid) toast(t('callRouteError'));
    _close(request);
  }

  @override
  Widget build(BuildContext context) {
    final request = _request;
    final options = _options;
    if (request == null || options.isEmpty || !request.valid) return const SizedBox.shrink();
    final ro = locale.value == 'ro';
    final title = ro ? 'Ieșire audio' : 'Audio output';
    String label(String kind) => switch (kind) {
      'speaker' => t('callSpeaker'),
      'ear' => ro ? 'Cască telefon' : 'Earpiece',
      'wired' => ro ? 'Căști cu fir' : 'Wired headset',
      _ => kind,
    };
    return BlockSemantics(
      child: RSheet(
        key: ObjectKey(request),
        label: title,
        onDismiss: () => _close(request),
        children: [
          RSheetTitle(title),
          for (final device in options)
            RBtn(key: ValueKey(device.id),
                text: '${device.active ? "✓ " : ""}${label(device.kind)}',
                onTap: () => _select(request, device.id, options)),
          RBtn(text: t('cancel'), kind: RBtnKind.ghost, onTap: () => _close(request)),
        ],
      ),
    );
  }
}

LucideData callDirection({required bool missed, required bool incoming}) =>
    missed
    ? const LucideData('Missed', [
        0,
        3,
        16,
        1,
        3,
        6,
        1,
        13,
        6,
        0,
        3,
        6,
        1,
        12,
        16,
        1,
        21,
        6,
      ])
    : incoming
    ? const LucideData('Incoming', [
        0,
        19,
        5,
        1,
        5,
        19,
        0,
        5,
        7,
        1,
        5,
        19,
        1,
        17,
        19,
      ])
    : const LucideData('Outgoing', [
        0,
        5,
        19,
        1,
        19,
        5,
        0,
        7,
        5,
        1,
        19,
        5,
        1,
        19,
        17,
      ]);

enum CallSymbol {
  mic,
  muted,
  video,
  videoOff,
  speaker,
  hangUp,
  answer,
  swap,
  mirror,
  pip,
  pending,
}

/// Match Signal Android's 48 dp controls and maximum 20 dp spacing.
/// Reduce the gaps before wrapping, never the touch targets.
class CallControls extends StatelessWidget {
  const CallControls({
    super.key,
    required this.children,
    this.incoming = false,
  });

  final List<Widget> children;
  final bool incoming;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final diameter = incoming ? 64.0 : 48.0;
      final gap = children.length < 2
          ? 0.0
          : (constraints.maxWidth - diameter * children.length) /
                (children.length - 1);
      return Wrap(
        alignment: WrapAlignment.center,
        spacing: gap.clamp(4.0, incoming ? 48.0 : 20.0),
        runSpacing: 8,
        children: children,
      );
    },
  );
}

class CallButton extends StatelessWidget {
  const CallButton({
    super.key,
    required this.symbol,
    required this.label,
    required this.onTap,
    this.onLongPress,
    this.toggled,
    this.incoming = false,
  });

  final CallSymbol symbol;
  final String label;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool? toggled;
  final bool incoming;

  @override
  Widget build(BuildContext context) {
    final floating = symbol == CallSymbol.pip || symbol == CallSymbol.mirror;
    final highlighted = switch (symbol) {
      CallSymbol.muted || CallSymbol.videoOff => true,
      CallSymbol.speaker || CallSymbol.mirror => toggled == true,
      _ => false,
    };
    final background = switch (symbol) {
      CallSymbol.hangUp => const Color(0xffed554f),
      CallSymbol.answer => const Color(0xff23b85b),
      _ when highlighted => const Color(0xffedf1ff),
      _ when floating => const Color(0xc920222b),
      _ => const Color(0xff353845),
    };
    final foreground = highlighted
        ? const Color(0xff151d2c)
        : const Color(0xffffffff);
    final diameter = incoming
        ? 64.0
        : floating
        ? 40.0
        : 48.0;
    final iconSize = incoming
        ? 30.0
        : floating
        ? 22.0
        : symbol == CallSymbol.swap
        ? 24.0
        : 26.0;
    return Pressable(
      label: label,
      toggled: toggled,
      onTap: onTap,
      onLongPress: onLongPress,
      radius: incoming ? 32 : 24,
      builder: (context, pressed) => SizedBox.square(
        dimension: incoming ? 64 : 48,
        child: Center(
          child: AnimatedScale(
            duration: motion(context, const Duration(milliseconds: 110)),
            scale: pressed ? .96 : 1,
            curve: Curves.easeOut,
            child: Container(
              height: diameter,
              width: diameter,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: pressed
                    ? Color.alphaBlend(const Color(0x23000000), background)
                    : background,
              ),
              child: CallGlyph(symbol, foreground, size: iconSize),
            ),
          ),
        ),
      ),
    );
  }
}

class CallGlyph extends StatelessWidget {
  const CallGlyph(this.symbol, this.color, {super.key, required this.size});
  final CallSymbol symbol;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (symbol == CallSymbol.pip) {
      return Lucide(
        const LucideData('Pip', [7, 2, 4, 20, 16, 2, 2, 7, 12, 11, 7, 6, 1, 1]),
        size: size,
        color: color,
      );
    }
    final icon = CustomPaint(
      size: Size.square(size),
      painter: _CallPainter(symbol, color),
    );
    return symbol == CallSymbol.pending ? RSpin(child: icon) : icon;
  }
}

class _CallPainter extends CustomPainter {
  const _CallPainter(this.symbol, this.color);

  final CallSymbol symbol;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final brush = Paint()..color = color;
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    if (symbol == CallSymbol.pending) {
      brush
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 2;
      canvas.drawArc(
        const Rect.fromLTWH(3, 3, 18, 18),
        -1.57,
        4.7,
        false,
        brush,
      );
    } else {
      for (final path in _paths[symbol]!) {
        canvas.drawPath(path, brush);
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_CallPainter old) =>
      old.symbol != symbol || old.color != color;
}
