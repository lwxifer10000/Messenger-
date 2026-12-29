import 'components/scene_background.dart';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../translations.dart' show t;
import 'lucide_icons.dart';
import 'design_tokens.dart';

export 'avatar_widget.dart';
export 'lucide_icons.dart';
export 'design_tokens.dart';

TextStyle rs(BuildContext context, TextStyle base, [Color? color]) =>
    base.copyWith(
      fontFamily: debugFontFamily ?? base.fontFamily ?? 'sans-serif',
      color: color ?? context.rc.text,
      decoration: TextDecoration.none,
    );

TextStyle monoStyle(BuildContext context, [TextStyle? base, Color? color]) =>
    RipploText.mono(rs(context, base ?? RipploText.body, color));

List<Widget> gapped(List<Widget> kids, double gap, {bool vertical = false}) {
  final out = <Widget>[];
  for (var i = 0; i < kids.length; i++) {
    if (i > 0) {
      out.add(vertical ? SizedBox(height: gap) : SizedBox(width: gap));
    }
    out.add(kids[i]);
  }
  return out;
}

abstract interface class Margined {
  double get marginTop;
  double get marginBottom;
}

double _mt(Widget w) => w is Margined ? (w as Margined).marginTop : 0;
double _mb(Widget w) => w is Margined ? (w as Margined).marginBottom : 0;

List<Widget> vstack(List<Widget> kids, {bool edges = false}) {
  final out = <Widget>[];
  if (kids.isEmpty) return out;
  if (edges && _mt(kids.first) > 0) {
    out.add(SizedBox(height: _mt(kids.first)));
  }
  for (var i = 0; i < kids.length; i++) {
    if (i > 0) {
      final g = math.max(_mb(kids[i - 1]), _mt(kids[i]));
      if (g > 0) out.add(SizedBox(height: g));
    }
    out.add(kids[i]);
  }
  if (edges && _mb(kids.last) > 0) {
    out.add(SizedBox(height: _mb(kids.last)));
  }
  return out;
}

class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.builder,
    this.onTap,
    this.onLongPress,
    this.radius = 0,
    this.label,
    this.hint,
    this.toggled,
    this.selected,
  });

  final Widget Function(BuildContext context, bool pressed) builder;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double radius;
  final String? label;
  final String? hint;
  final bool? toggled;
  final bool? selected;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _pressed = false;
  bool _focused = false;

  void _setPressed(bool v) {
    if (_pressed != v) setState(() => _pressed = v);
  }

  @override
  Widget build(BuildContext context) {
    final on = widget.onTap != null;
    Widget w = widget.builder(context, _pressed && on);
    if (_focused && on) {
      w = Stack(
        clipBehavior: Clip.none,
        children: [
          w,
          Positioned(
            left: -kFocusOutline * 2,
            top: -kFocusOutline * 2,
            right: -kFocusOutline * 2,
            bottom: -kFocusOutline * 2,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(
                    widget.radius + kFocusOutline * 2,
                  ),
                  border: Border.all(
                    color: context.rc.actionText,
                    width: kFocusOutline,
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    }
    return FocusableActionDetector(
      enabled: on,
      onShowFocusHighlight: (v) => setState(() => _focused = v),
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onTap?.call();
            return null;
          },
        ),
      },
      child: Semantics(
        button: widget.toggled == null,
        toggled: widget.toggled,
        selected: widget.selected,
        enabled: on,
        label: widget.label,
        hint: widget.hint,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: on ? (_) => _setPressed(true) : null,
          onTapUp: on ? (_) => _setPressed(false) : null,
          onTapCancel: on ? () => _setPressed(false) : null,
          onTap: widget.onTap,
          onLongPress: on ? widget.onLongPress : null,
          child: w,
        ),
      ),
    );
  }
}

class RSpin extends StatefulWidget {
  const RSpin({
    super.key,
    required this.child,
    this.active = true,
    this.duration = kSpinDuration,
  });

  final Duration duration;

  final Widget child;
  final bool active;

  @override
  State<RSpin> createState() => _RSpinState();
}

class _RSpinState extends State<RSpin> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: widget.duration,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(RSpin old) {
    super.didUpdateWidget(old);
    if (widget.duration != old.duration) {
      _c.stop();
      _c.duration = widget.duration;
    }
    _sync();
  }

  void _sync() {
    final run = widget.active && !MediaQuery.disableAnimationsOf(context);
    if (run && !_c.isAnimating) {
      _c.repeat();
    } else if (!run && _c.isAnimating) {
      _c.stop();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      RotationTransition(turns: _c, child: widget.child);
}

class RPage extends StatelessWidget {
  const RPage({
    super.key,
    required this.children,
    this.full = false,
    this.lazy = false,
    this.keepClearOfBars = false,
    this.fadeEdges = true,
    this.fixedViewport = false,
    this.fixedHeader,
    this.controller,
  });

  final List<Widget> children;
  final bool full;
  final bool lazy;
  final bool keepClearOfBars;
  final bool fadeEdges;
  // A single interactive child owns its gestures and any nested scrolling.
  final bool fixedViewport;
  final Widget? fixedHeader;
  final ScrollController? controller;

  // Fade only the edge strips, without compositing the whole scrolling list.
  Widget _edge(Color color, {double? top, double? bottom}) => Positioned(
    top: top,
    bottom: bottom,
    left: 0,
    right: 0,
    height: top != null ? 18 : 24,
    child: IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: top != null ? Alignment.topCenter : Alignment.bottomCenter,
            end: top != null ? Alignment.bottomCenter : Alignment.topCenter,
            colors: [color, color.withValues(alpha: 0)],
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    final pad = MediaQuery.paddingOf(context);
    final top = pad.top + kPageTop;
    // Keep the viewport itself between the status bar and the floating tabs.
    // Scroll padding alone only protects the first and last items.
    final inset = keepClearOfBars && !full;
    final bottom = inset ? RTabBar.clearance(context) : 0.0;
    final items = vstack(children, edges: true);
    Widget column() =>
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: items);
    final Widget body;
    if (fixedViewport) {
      body = Padding(
        padding: EdgeInsets.fromLTRB(
          kPagePadX, inset ? kPageTop : top, kPagePadX, inset ? 8.0 : pad.bottom + 8.0,
        ),
        child: ClipRect(child: children.single),
      );
    } else if (full) {
      body = ClipRect(
        child: Padding(
          padding: EdgeInsets.fromLTRB(kPagePadX, top, kPagePadX, 0),
          child: column(),
        ),
      );
    } else {
      final padding = EdgeInsets.fromLTRB(
        kPagePadX,
        inset ? kPageTop : top,
        kPagePadX,
        inset
            ? math.max(kPad, kPageBottomReserve - bottom)
            : pad.bottom + kPageBottomReserve,
      );
      body = lazy
          ? ListView(controller: controller, padding: padding, children: items)
          : SingleChildScrollView(
              controller: controller,
              padding: padding,
              child: column(),
            );
    }
    return DefaultTextStyle(
      style: rs(context, RipploText.body),
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: c.bg),
          if (c.art != null)
            SceneBackground(c.art!)
          else
            Positioned(
              left: 0,
              top: 0,
              right: 0,
              height: kGlowHeight,
              child: DecoratedBox(
                decoration: BoxDecoration(gradient: c.pageGradient),
              ),
            ),
          if (inset)
            Padding(
              padding: EdgeInsets.only(
                top: pad.top,
                bottom: pad.bottom + bottom,
              ),
              child: fixedHeader == null
                  ? body
                  : Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(
                            6,
                            8,
                            kPagePadX,
                            2,
                          ),
                          child: fixedHeader,
                        ),
                        Expanded(child: body),
                      ],
                    ),
            )
          else
            body,
          if (inset && fadeEdges) ...[
            _edge(
              Color.alphaBlend(
                Color.lerp(
                  c.glowStart,
                  c.glowEnd,
                  (pad.top / kGlowHeight).clamp(0, 1),
                )!,
                c.bg,
              ),
              top: pad.top,
            ),
            _edge(c.bg, bottom: pad.bottom + bottom),
          ],
        ],
      ),
    );
  }
}

class RBlock extends StatelessWidget implements Margined {
  const RBlock({super.key, required this.children});

  final List<Widget> children;

  @override
  double get marginTop => children.isEmpty ? 0 : _mt(children.first);

  @override
  double get marginBottom => children.isEmpty ? 0 : _mb(children.last);

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: vstack(children),
  );
}

class RInline extends StatelessWidget {
  const RInline({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      Align(alignment: Alignment.centerLeft, child: child);
}

class RHdr extends StatelessWidget {
  const RHdr({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: kHdrMin),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: gapped(children, 8),
    ),
  );
}

class RHdrTitle extends StatelessWidget {
  const RHdrTitle(this.text, {super.key, this.sub, this.fit = false});
  final bool fit;

  final String text;
  final String? sub;

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    final h1 = Text(
      text,
      style: rs(
        context,
        RipploText.h1,
      ).copyWith(fontWeight: FontWeight.w600, letterSpacing: -.6),
    );
    return Expanded(
      child: sub == null
          ? fit
                ? FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerStart,
                    child: h1,
                  )
                : h1
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                h1,
                Text(sub!, style: rs(context, RipploText.sub, c.text2)),
              ],
            ),
    );
  }
}

class RIconBtn extends StatelessWidget {
  const RIconBtn({
    super.key,
    this.icon,
    this.child,
    this.onTap,
    this.spin = false,
    this.size = kIconSize,
    this.stroke = kIconStroke,
    this.color,
    this.label,
  });

  final LucideData? icon;
  final Widget? child;
  final VoidCallback? onTap;
  final bool spin;
  final double size;
  final double stroke;
  final Color? color;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    Widget inner =
        child ??
        Lucide(icon!, size: size, strokeWidth: stroke, color: color ?? c.text);
    if (spin) inner = RSpin(child: inner);
    return Pressable(
      onTap: onTap,
      label: label,
      radius: kIconBtn / 2,
      builder: (context, pressed) => AnimatedContainer(
        duration: motion(context, const Duration(milliseconds: 110)),
        curve: kMotionCurve,
        width: kIconBtn,
        height: kIconBtn,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: c.text.withValues(alpha: pressed ? .12 : 0),
        ),
        child: inner,
      ),
    );
  }
}

/// Shared row for both chat and message context menus.
class RMenuAction extends StatelessWidget {
  const RMenuAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.danger = false,
  });
  final LucideData icon;
  final String label;
  final VoidCallback onTap;
  final bool danger;
  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    final ink = danger ? c.danger : c.text;
    return Pressable(
      radius: 12,
      onTap: onTap,
      builder: (context, pressed) => AnimatedContainer(
        duration: motion(context, const Duration(milliseconds: 110)),
        curve: kMotionCurve,
        constraints: const BoxConstraints(minHeight: kBtnMin),
        margin: const EdgeInsets.symmetric(horizontal: 4),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: ink.withValues(alpha: pressed ? .105 : 0),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Lucide(icon, size: 21, color: danger ? ink : c.text2),
            const SizedBox(width: 12),
            Expanded(
              child: Text(label, style: rs(context, RipploText.body, ink)),
            ),
          ],
        ),
      ),
    );
  }
}

class RSelectionMark extends StatelessWidget {
  const RSelectionMark({super.key, required this.checked});
  final bool checked;
  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    return AnimatedContainer(
      duration: motion(context, kMotion),
      curve: kMotionCurve,
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: checked ? c.action : c.action.withValues(alpha: 0),
        border: Border.all(
          width: 1.5,
          color: checked ? c.actionText : c.text2.withValues(alpha: .65),
        ),
      ),
      child: checked
          ? Lucide(
              LucideIcons.check,
              size: 15,
              strokeWidth: 2.5,
              color: c.onAction,
            )
          : null,
    );
  }
}

enum RBtnKind { primary, ghost, danger }

class RBtn extends StatelessWidget {
  const RBtn({
    super.key,
    this.text,
    this.child,
    this.icon,
    this.iconSize = 20,
    this.iconStroke = 2,
    this.onTap,
    this.kind = RBtnKind.primary,
    this.sm = false,
    this.block = false,
  });

  final String? text;
  final Widget? child;
  final LucideData? icon;
  final double iconSize;
  final double iconStroke;
  final VoidCallback? onTap;
  final RBtnKind kind;
  final bool sm;
  final bool block;

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    final radius = sm ? 12.0 : kRadiusButton;
    final (Color bg, Color fg) = switch (kind) {
      RBtnKind.primary when onTap == null => (c.surface2, c.text2),
      RBtnKind.primary => (c.action, c.onAction),
      RBtnKind.ghost => (c.surface2, c.text),
      RBtnKind.danger => (c.danger.withValues(alpha: .12), c.danger),
    };
    final style = rs(
      context,
      sm ? RipploText.btnSm : RipploText.btn,
      fg,
    ).copyWith(fontWeight: FontWeight.w600);
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: gapped([
        if (icon != null)
          Lucide(icon!, size: iconSize, strokeWidth: iconStroke, color: fg),
        ?child,
        if (text != null)
          Flexible(
            child: Text(text!, style: style, textAlign: TextAlign.center),
          ),
      ], kBtnGap),
    );
    Widget w = Pressable(
      onTap: onTap,
      radius: radius,
      builder: (context, pressed) => AnimatedScale(
        scale: pressed ? kPressScale : 1,
        duration: motion(context, kMotion),
        curve: kMotionCurve,
        child: AnimatedContainer(
          duration: motion(context, kMotion),
          curve: kMotionCurve,
          // Keep the full hit target while giving stacked actions breathing room.
          margin: EdgeInsets.symmetric(vertical: sm ? 4 : 2),
          constraints: BoxConstraints(minHeight: sm ? kBtnSmMin : kBtnMin - 4),
          padding: EdgeInsets.symmetric(
            horizontal: sm ? kBtnSmPadX : kBtnPadX,
            vertical: sm ? 4 : 8,
          ),
          alignment: Alignment.center,
          decoration: c.control(
            pressed ? Color.lerp(bg, fg, .10)! : bg,
            radius: radius,
            primary: kind == RBtnKind.primary && onTap != null,
            destructive: kind == RBtnKind.danger,
          ),
          child: DefaultTextStyle(style: style, child: content),
        ),
      ),
    );
    if (onTap == null) {
      w = Opacity(
        opacity: kind == RBtnKind.primary ? .72 : kDisabledOpacity,
        child: w,
      );
    }
    return block ? SizedBox(width: double.infinity, child: w) : w;
  }
}

enum RChipKind { plain, ok, bad, warn }

class RChip extends StatelessWidget {
  const RChip(
    this.text, {
    super.key,
    this.kind = RChipKind.plain,
    this.icon,
    this.iconSize = 12,
  });

  final String text;
  final RChipKind kind;
  final LucideData? icon;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    final fg = switch (kind) {
      RChipKind.plain => c.text2,
      RChipKind.ok => c.ok,
      RChipKind.bad => c.danger,
      RChipKind.warn => c.warn,
    };
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: kChipPadX,
        vertical: kChipPadY,
      ),
      decoration: BoxDecoration(
        color: kind == RChipKind.plain
            ? c.surface2
            : fg.withValues(alpha: .105),
        borderRadius: BorderRadius.circular(kRadiusPill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: gapped([
          if (icon != null)
            Lucide(icon!, size: iconSize, strokeWidth: 2, color: fg),
          Flexible(child: Text(text, style: rs(context, RipploText.chip, fg))),
        ], kChipGap),
      ),
    );
  }
}

class RDot extends StatelessWidget {
  const RDot({super.key});

  @override
  Widget build(BuildContext context) => Positioned(
    top: kDotTop,
    right: kDotRight,
    child: Container(
      width: kDotSize,
      height: kDotSize,
      decoration: BoxDecoration(
        color: context.rc.danger,
        shape: BoxShape.circle,
      ),
    ),
  );
}

class RBadge extends StatelessWidget {
  const RBadge(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    return Container(
      constraints: const BoxConstraints(minWidth: kBadgeMin),
      height: kBadgeMin,
      padding: const EdgeInsets.symmetric(horizontal: kBadgePadX),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: c.action,
        borderRadius: BorderRadius.circular(kRadiusPill),
      ),
      child: Text(
        text,
        style: rs(context, RipploText.badge, c.onAction),
        maxLines: 1,
      ),
    );
  }
}

class RSection extends StatelessWidget implements Margined {
  const RSection(this.text, {super.key});

  final String text;

  @override
  double get marginTop => 12;

  @override
  double get marginBottom => 6;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: Text(
      text.toUpperCase(),
      style: rs(context, RipploText.section, context.rc.text2),
    ),
  );
}

class _RowScope extends InheritedWidget {
  const _RowScope({required this.first, required super.child});

  final bool first;

  static bool firstOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_RowScope>()?.first ?? true;

  @override
  bool updateShouldNotify(_RowScope old) => first != old.first;
}

class RRows extends StatelessWidget {
  const RRows({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      for (var i = 0; i < children.length; i++)
        _RowScope(first: i == 0, child: children[i]),
    ],
  );
}

/// Material and icon palette limited to settings and its detail panels.
class SettingsStyle extends InheritedWidget {
  const SettingsStyle({super.key, required super.child});
  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SettingsStyle>() != null;

  @override
  bool updateShouldNotify(SettingsStyle oldWidget) => false;

  static Color tint(BuildContext context, LucideData icon) {
    final c = context.rc;
    return switch (icon) {
      LucideIcons.bramblePeers ||
      LucideIcons.wifi ||
      LucideIcons.refreshCw ||
      LucideIcons.radioTower ||
      LucideIcons.download ||
      LucideIcons.bluetooth ||
      LucideIcons.checkCheck =>
        c.light ? const Color(0xff195eb9) : const Color(0xff84baff),
      LucideIcons.simplexChat ||
      LucideIcons.lock ||
      LucideIcons.shieldCheck ||
      LucideIcons.batteryCharging ||
      LucideIcons.foldedMap ||
      LucideIcons.keyRound ||
      LucideIcons.pulse =>
        c.light ? const Color(0xff00755f) : const Color(0xff67dcc4),
      LucideIcons.nostrRelays ||
      LucideIcons.torLayers ||
      LucideIcons.users ||
      LucideIcons.historyClock ||
      LucideIcons.quietMoon ||
      LucideIcons.channelSliders ||
      LucideIcons.picture ||
      LucideIcons.qrCode =>
        c.light ? const Color(0xff6945bb) : const Color(0xffbba5ff),
      LucideIcons.bell || LucideIcons.pause || LucideIcons.shieldQuestion =>
        c.light ? const Color(0xff955508) : const Color(0xffffc775),
      _ => Color.lerp(c.actionText, c.text, .14)!,
    };
  }
}

class RCard extends StatelessWidget implements Margined {
  const RCard({
    super.key,
    required this.children,
    this.pad = false,
    this.borderColor,
    this.marginBottom = kCardMarginBottom,
  });

  final List<Widget> children;
  final bool pad;
  final Color? borderColor;

  @override
  final double marginBottom;

  @override
  double get marginTop => 0;

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    Widget body = RRows(
      children: [
        for (final child in children)
          if (!pad && child is RBtn)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 1),
              child: child,
            )
          else
            child,
      ],
    );
    if (pad) body = Padding(padding: const EdgeInsets.all(kPad), child: body);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: c.panel(edge: borderColor),
      child: body,
    );
  }
}

class RRow extends StatelessWidget {
  const RRow({
    super.key,
    required this.children,
    this.onTap,
    this.crossAxis = CrossAxisAlignment.center,
    this.color,
    this.compact = false,
  });

  final List<Widget> children;
  final VoidCallback? onTap;
  final CrossAxisAlignment crossAxis;
  final Color? color;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    final first = _RowScope.firstOf(context);
    final row = Container(
      width: double.infinity,
      constraints: const BoxConstraints(minHeight: kRowMin),
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 8 : kRowPadX,
        vertical: children.any((child) => child is RSwitch) ? 4 : kRowPadY,
      ),
      decoration: BoxDecoration(
        border: first
            ? null
            : Border(top: BorderSide(color: c.divider, width: .5)),
      ),
      child: DefaultTextStyle(
        style: rs(context, RipploText.body, color),
        child: Row(
          crossAxisAlignment: crossAxis,
          children: gapped(children, compact ? 6 : kRowGap),
        ),
      ),
    );
    if (onTap == null) return row;
    return Pressable(
      onTap: onTap,
      builder: (_, pressed) => ColoredBox(
        color: pressed ? c.surface2 : const Color(0x00000000),
        child: row,
      ),
    );
  }
}

/// A chevron is reserved for rows that open another view.
class REntry extends StatelessWidget {
  const REntry(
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

class RIconFrame extends StatelessWidget {
  const RIconFrame(this.icon, {super.key, this.color});

  final LucideData icon;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    final settings = SettingsStyle.of(context);
    final ink =
        color ??
        (settings
            ? SettingsStyle.tint(context, icon)
            : Color.lerp(c.actionText, c.text, .17)!);
    return Container(
      width: kIconFrameSize,
      height: kIconFrameSize,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: ink.withValues(alpha: c.light ? .085 : .115),
        borderRadius: BorderRadius.circular(kIconFrameRadius),
      ),
      child: Lucide(
        icon,
        size: kIconFrameGlyph,
        strokeWidth: kIconStroke,
        color: ink,
      ),
    );
  }
}

class RLabel extends StatelessWidget {
  const RLabel(this.text, {super.key, this.color});

  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) =>
      Text(text, style: rs(context, RipploText.rowLabel, color));
}

class RHint extends StatelessWidget {
  const RHint(this.text, {super.key, this.color});

  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: rs(context, RipploText.rowHint, color ?? context.rc.text2),
  );
}

class RVal extends StatelessWidget {
  const RVal(this.text, {super.key, this.color});

  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: rs(context, RipploText.rowVal, color ?? context.rc.text2),
  );
}

class RMono extends StatelessWidget {
  const RMono(this.text, {super.key, this.style, this.color});

  final String text;
  final TextStyle? style;
  final Color? color;

  @override
  Widget build(BuildContext context) =>
      Text(text, style: monoStyle(context, style, color ?? style?.color));
}

class RPad extends StatelessWidget {
  const RPad({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      Padding(padding: const EdgeInsets.all(kPad), child: child);
}

class RSeg<T> extends StatelessWidget {
  const RSeg({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
    this.icons = const {},
    this.tonal = false,
  });

  final bool tonal;
  final Map<T, LucideData> icons;
  final List<(T, String)> options;
  final T value;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: kSegPad),
      decoration: BoxDecoration(
        color: c.surface2,
        borderRadius: BorderRadius.circular(kRadiusPill),
      ),
      child: Row(
        children: [
          for (final (v, label) in options)
            Expanded(
              child: Pressable(
                radius: kRadiusPill,
                selected: v == value,
                onTap: () => onChanged(v),
                builder: (context, pressed) {
                  final on = v == value;
                  final fg = on ? (tonal ? c.text : c.onAction) : c.text2;
                  final glyph = icons[v];
                  final compact =
                      MediaQuery.sizeOf(context).width < 355 ||
                      MediaQuery.textScalerOf(context).scale(14) > 16;
                  return AnimatedContainer(
                    duration: motion(context, kMotion),
                    curve: kMotionCurve,
                    margin: const EdgeInsets.symmetric(vertical: kSegPad),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 6,
                    ),
                    constraints: const BoxConstraints(minHeight: kSegBtnMin),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: on
                          ? Color.lerp(
                              tonal ? c.surface : c.action,
                              fg,
                              pressed ? .10 : 0,
                            )
                          : c.text.withValues(alpha: pressed ? .08 : 0),
                      borderRadius: BorderRadius.circular(kRadiusPill),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (!compact && glyph != null) ...[
                          Lucide(glyph, size: 17, color: fg),
                          const SizedBox(width: 6),
                        ],
                        Flexible(
                          child: Text(
                            label,
                            textAlign: TextAlign.center,
                            style: rs(
                              context,
                              on ? RipploText.segOn : RipploText.seg,
                              fg,
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class RSwatches extends StatelessWidget {
  const RSwatches({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 3),
    child: Wrap(
      spacing: kSwatchGap,
      runSpacing: kSwatchGap,
      children: children,
    ),
  );
}

enum RSwatchKind { color, rainbow, none }

class RSwatch extends StatelessWidget {
  const RSwatch({
    super.key,
    this.color,
    this.kind = RSwatchKind.color,
    this.selected = false,
    this.onTap,
    this.label,
  });

  final Color? color;
  final RSwatchKind kind;
  final bool selected;
  final VoidCallback? onTap;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    Widget fill;
    switch (kind) {
      case RSwatchKind.color:
        fill = DecoratedBox(
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        );
      case RSwatchKind.rainbow:
        fill = const DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: SweepGradient(
              startAngle: -math.pi / 2,
              endAngle: 3 * math.pi / 2,
              colors: kRainbow,
            ),
          ),
        );
      case RSwatchKind.none:
        fill = ClipOval(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: c.surface2,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  const Color(0x00000000),
                  const Color(0x00000000),
                  c.danger,
                  c.danger,
                  const Color(0x00000000),
                  const Color(0x00000000),
                ],
                stops: const [0, .46, .46, .54, .54, 1],
              ),
            ),
          ),
        );
    }
    return Pressable(
      onTap: onTap,
      radius: kSwatchSize / 2,
      label: label,
      selected: selected,
      builder: (context, _) => Container(
        margin: const EdgeInsets.all((kBtnMin - kSwatchSize) / 2),
        width: kSwatchSize,
        height: kSwatchSize,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          boxShadow: selected ? swatchRing(c) : null,
        ),
        child: fill,
      ),
    );
  }
}

class RSwitch extends StatelessWidget {
  const RSwitch({super.key, required this.value, this.onChanged, this.label});

  final bool value;
  final ValueChanged<bool>? onChanged;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    return Pressable(
      radius: kRadiusPill,
      toggled: value,
      label: label,
      onTap: onChanged == null ? null : () => onChanged!(!value),
      builder: (context, _) => Container(
        margin: const EdgeInsets.symmetric(vertical: (kBtnMin - kSwitchH) / 2),
        width: kSwitchW,
        height: kSwitchH,
        decoration: BoxDecoration(
          color: value ? c.action : Color.lerp(c.surface2, c.text2, .32),
          borderRadius: BorderRadius.circular(kRadiusPill),
        ),
        child: Stack(
          children: [
            AnimatedPositioned(
              duration: motion(context, kSwitchDuration),
              curve: kSwitchCurve,
              left: kSwitchInset + (value ? kSwitchTravel : 0),
              top: kSwitchInset,
              width: kSwitchKnob,
              height: kSwitchKnob,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: value ? c.onAction : c.surface,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class HeaderSearch extends StatelessWidget {
  const HeaderSearch({super.key, this.controller, required this.onChanged});
  final TextEditingController? controller;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => Expanded(
    child: TextField(
      controller: controller,
      autofocus: true,
      style: rs(context, RipploText.body),
      cursorColor: context.rc.actionText,
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        hintText: t('search'),
        border: InputBorder.none,
      ),
      onChanged: onChanged,
    ),
  );
}

class RField extends StatefulWidget implements Margined {
  const RField({
    super.key,
    this.controller,
    this.focusNode,
    this.hint,
    this.onChanged,
    this.onSubmitted,
    this.enabled = true,
    this.search = false,
    this.compactSearch = false,
    this.onCloseSearch,
    this.obscure = false,
    this.privateInput = false,
    this.maxLength,
    this.maxLines = 1,
    this.keyboardType,
    this.textInputAction,
    this.autofocus = false,
    this.inputFormatters,
    this.label,
    this.autofillHints,
  });

  final Iterable<String>? autofillHints;
  final TextEditingController? controller;
  final FocusNode? focusNode;
  final String? hint;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final bool enabled;
  final bool search;
  final bool compactSearch;
  final VoidCallback? onCloseSearch;
  final bool obscure;
  final bool privateInput;
  final int? maxLength;
  final int maxLines;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final bool autofocus;
  final List<TextInputFormatter>? inputFormatters;
  final String? label;

  @override
  double get marginTop => search ? 4 : 0;

  @override
  double get marginBottom => search ? 8 : 0;

  @override
  State<RField> createState() => _RFieldState();
}

class _RFieldState extends State<RField> {
  FocusNode? _own;
  bool _focused = false;

  FocusNode get _node => widget.focusNode ?? (_own ??= FocusNode());

  @override
  void initState() {
    super.initState();
    _node.addListener(_onFocus);
  }

  @override
  void didUpdateWidget(RField old) {
    super.didUpdateWidget(old);
    if (old.focusNode != widget.focusNode) {
      (old.focusNode ?? _own)?.removeListener(_onFocus);
      _node.addListener(_onFocus);
    }
  }

  void _onFocus() {
    if (_focused != _node.hasFocus) setState(() => _focused = _node.hasFocus);
  }

  @override
  void dispose() {
    _node.removeListener(_onFocus);
    _own?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    final compact = widget.search && widget.compactSearch;
    final style = rs(
      context,
      compact ? RipploText.rowHint : RipploText.body,
      c.text,
    );
    return AnimatedContainer(
      duration: motion(context, kMotion),
      curve: kMotionCurve,
      constraints: BoxConstraints(minHeight: compact ? 48 : kFieldMin),
      padding: compact
          ? const EdgeInsetsDirectional.only(start: 15, end: 2)
          : const EdgeInsets.symmetric(horizontal: kFieldPadX),
      alignment: Alignment.centerLeft,
      decoration: compact
          ? BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              border: Border.all(
                color: c.actionText.withValues(alpha: _focused ? .7 : .22),
              ),
              gradient: LinearGradient(
                colors: [
                  Color.alphaBlend(
                    c.action.withValues(alpha: _focused ? .13 : .07),
                    c.surface2,
                  ),
                  c.surface2,
                ],
              ),
            )
          : c.field(focused: _focused),
      child: Material(
        type: MaterialType.transparency,
        child: TextField(
          controller: widget.controller,
          focusNode: _node,
          textAlignVertical: compact ? TextAlignVertical.center : null,
          enabled: widget.enabled,
          autofillHints: widget.autofillHints,
          obscureText: widget.obscure,
          enableSuggestions: !widget.obscure && !widget.privateInput,
          autocorrect: !widget.obscure && !widget.privateInput,
          enableIMEPersonalizedLearning:
              !widget.obscure && !widget.privateInput,
          maxLength: widget.maxLength,
          maxLines: widget.maxLines,
          minLines: 1,
          autofocus: widget.autofocus,
          keyboardType: widget.keyboardType,
          textInputAction: widget.textInputAction,
          inputFormatters: widget.inputFormatters,
          onChanged: widget.onChanged,
          onSubmitted: widget.onSubmitted,
          style: style,
          cursorColor: c.text,
          decoration: InputDecoration(
            isCollapsed: true,
            suffixIcon: widget.onCloseSearch == null
                ? null
                : RIconBtn(
                    icon: LucideIcons.x,
                    label: t('close'),
                    size: 19,
                    color: c.actionText,
                    onTap: widget.onCloseSearch,
                  ),
            prefixIcon: widget.search
                ? Align(
                    alignment: Alignment.centerLeft,
                    widthFactor: 1,
                    heightFactor: 1,
                    child: Lucide(
                      LucideIcons.search,
                      size: compact ? 18 : 21,
                      color: compact ? c.actionText : c.text2,
                    ),
                  )
                : null,
            prefixIconConstraints: const BoxConstraints.tightFor(
              width: 28,
              height: 20,
            ),
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            disabledBorder: InputBorder.none,
            contentPadding: EdgeInsets.zero,
            counterText: '',
            hintText: widget.hint,
            hintStyle: style.copyWith(color: c.text2),
          ),
        ),
      ),
    );
  }
}

class RListRow extends StatelessWidget {
  const RListRow({super.key, required this.children, this.onTap});

  final List<Widget> children;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    return Pressable(
      onTap: onTap,
      radius: kRadiusListRow,
      builder: (context, pressed) => Container(
        width: double.infinity,
        constraints: const BoxConstraints(minHeight: kListRowMin),
        padding: const EdgeInsets.symmetric(
          horizontal: kListRowPadX,
          vertical: kListRowPadY,
        ),
        decoration: BoxDecoration(
          color: pressed ? c.surface : null,
          borderRadius: BorderRadius.circular(kRadiusListRow),
        ),
        child: DefaultTextStyle(
          style: rs(context, RipploText.body),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: gapped(children, kListRowGap),
          ),
        ),
      ),
    );
  }
}

class RListName extends StatelessWidget {
  const RListName(this.text, {super.key, this.color});
  final Color? color;

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    maxLines: 1,
    softWrap: false,
    overflow: TextOverflow.ellipsis,
    style: rs(
      context,
      RipploText.listName,
      color,
    ).copyWith(fontWeight: FontWeight.w600, letterSpacing: -.15),
  );
}

class RListPrev extends StatelessWidget {
  const RListPrev({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => DefaultTextStyle(
    style: rs(context, RipploText.listPrev, context.rc.text2),
    maxLines: 1,
    softWrap: false,
    overflow: TextOverflow.ellipsis,
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: gapped([
        for (final w in children) w is Text ? Flexible(child: w) : w,
      ], 4),
    ),
  );
}

class RListMeta extends StatelessWidget {
  const RListMeta({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => DefaultTextStyle(
    style: rs(context, RipploText.listMeta, context.rc.text2),
    textAlign: TextAlign.right,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: gapped(children, 4, vertical: true),
    ),
  );
}

class RTabItem {
  const RTabItem({
    required this.path,
    required this.icon,
    required this.label,
    this.alert = false,
  });

  final String path;
  final LucideData icon;
  final String label;
  final bool alert;
}

class RTabBar extends StatelessWidget {
  const RTabBar({
    super.key,
    required this.items,
    required this.current,
    required this.onSelect,
    this.navLabel,
    this.alertLabel,
  });

  final List<RTabItem> items;
  final String current;
  final ValueChanged<String> onSelect;
  final String? navLabel;
  final String? alertLabel;

  static double actionBottom(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final bottom = MediaQuery.paddingOf(context).bottom;
    // Use the free space beside the tabs on short, wide screens.
    if (size.height < 450 &&
        size.width >= 600 &&
        MediaQuery.textScalerOf(context).scale(14) <= 21) {
      return bottom + kTabBarBottom + kTabBarPad;
    }
    return bottom + clearance(context) + 8;
  }

  static double clearance(BuildContext context) {
    const label = RipploText.tab;
    final height =
        MediaQuery.textScalerOf(context).scale(label.fontSize!) * label.height!;
    return kTabBarBottom +
        2 * (kTabBarPad + kTabPadY) +
        math.max(kIconSize, height.ceilToDouble()) +
        kPageTop;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    final sab = MediaQuery.paddingOf(context).bottom;
    final radius = BorderRadius.circular(kRadiusPill);
    return Positioned(
      left: 0,
      right: 0,
      bottom: sab + kTabBarBottom,
      child: Center(
        heightFactor: 1,
        child: Semantics(
          container: true,
          label: navLabel,
          child: ClipRRect(
            borderRadius: radius,
            child: BackdropFilter(
              filter: ImageFilter.blur(
                sigmaX: kTabBarBlur,
                sigmaY: kTabBarBlur,
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Color.lerp(c.tabBg, c.surface, .5),
                  borderRadius: radius,
                  border: c.outline,
                ),
                child: Padding(
                  padding: const EdgeInsets.all(kTabBarPad),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: gapped([
                      for (final it in items) _tab(context, c, it),
                    ], kTabBarGap),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _tab(BuildContext context, RipploColors c, RTabItem it) {
    final on = it.path == current;
    final fg = on ? c.onAction : c.text2;
    final duration = motion(context, kMotion);
    final maxLabel =
        MediaQuery.sizeOf(context).width -
        (kIconSize + 2 * kTabPadX) * items.length -
        kTabBarGap * (items.length - 1) -
        2 * kTabBarPad -
        kTabGap -
        4;
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: gapped([
        Lucide(it.icon, size: kIconSize, strokeWidth: kIconStroke, color: fg),
        if (on && maxLabel > 0)
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxLabel),
            child: ExcludeSemantics(
              child: Text(
                it.label,
                style: rs(
                  context,
                  RipploText.tab,
                  fg,
                ).copyWith(fontWeight: FontWeight.w600),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
      ], kTabGap),
    );
    return Pressable(
      radius: kRadiusPill,
      label: it.label,
      selected: on,
      onTap: () => onSelect(it.path),
      builder: (context, pressed) => Stack(
        clipBehavior: Clip.none,
        children: [
          AnimatedContainer(
            duration: motion(context, kMotion),
            curve: kMotionCurve,
            padding: const EdgeInsets.symmetric(
              horizontal: kTabPadX,
              vertical: kTabPadY,
            ),
            decoration: BoxDecoration(
              color: on
                  ? (pressed ? Color.lerp(c.action, c.onAction, .10) : c.action)
                  : c.action.withValues(alpha: pressed ? .12 : 0),
              borderRadius: BorderRadius.circular(kRadiusPill),
            ),
            child: duration == Duration.zero
                ? content
                : AnimatedSize(
                    duration: duration,
                    curve: kMotionCurve,
                    child: content,
                  ),
          ),
          if (it.alert)
            Positioned(
              top: kDotTop,
              right: kDotRight,
              child: Semantics(
                label: alertLabel,
                image: true,
                child: Container(
                  width: kDotSize,
                  height: kDotSize,
                  decoration: BoxDecoration(
                    color: c.danger,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class RSheet extends StatelessWidget {
  const RSheet({
    super.key,
    required this.children,
    required this.onDismiss,
    this.label,
  });

  final List<Widget> children;
  final VoidCallback onDismiss;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    final mq = MediaQuery.of(context);
    final kb = mq.viewInsets.bottom;
    final sab = math.max(0.0, mq.padding.bottom - kb);
    return REnter(
      builder: (context, v, _) => Stack(
        fit: StackFit.expand,
        children: [
          Semantics(
            button: true,
            label: t('dismissSheet'),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onDismiss,
              child: Opacity(
                opacity: v,
                child: const ColoredBox(color: kScrim),
              ),
            ),
          ),
          FractionalTranslation(
            translation: Offset(0, (1 - v) * kSheetSlide),
            child: Padding(
              padding: EdgeInsets.only(bottom: kb),
              child: Align(
                alignment: Alignment.bottomCenter,
                child: LayoutBuilder(
                  builder: (context, bc) => ConstrainedBox(
                    constraints: BoxConstraints(
                      minWidth: math.min(kSheetMaxWidth, bc.maxWidth),
                      maxWidth: math.min(kSheetMaxWidth, bc.maxWidth),
                      maxHeight: bc.maxHeight * kSheetMaxHeightFraction,
                    ),
                    child: Semantics(
                      container: true,
                      scopesRoute: true,
                      explicitChildNodes: true,
                      namesRoute: label != null,
                      label: label,
                      child: Listener(
                        behavior: HitTestBehavior.opaque,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: c.light
                                ? c.bg
                                : Color.lerp(c.bg, c.surface, .45),
                            borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(kRadiusSheet),
                            ),
                          ),
                          child: SingleChildScrollView(
                            padding: EdgeInsets.fromLTRB(
                              kSheetPad,
                              8,
                              kSheetPad,
                              sab + kSheetPad,
                            ),
                            child: DefaultTextStyle(
                              style: rs(context, RipploText.body),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Center(
                                    child: Container(
                                      width: 36,
                                      height: 4,
                                      margin: const EdgeInsets.only(bottom: 10),
                                      decoration: BoxDecoration(
                                        color: c.text2.withValues(alpha: .42),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                    ),
                                  ),
                                  ...vstack(children, edges: true),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class REnter extends StatelessWidget {
  const REnter({super.key, required this.builder, this.child});

  final ValueWidgetBuilder<double> builder;
  final Widget? child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: motion(context, kMotion),
    curve: kMotionCurve,
    builder: builder,
    child: child,
  );
}

class RActionHeader extends StatelessWidget implements Margined {
  const RActionHeader(
    this.title,
    this.dismiss,
    this.dismissLabel, {
    super.key,
    this.leading,
    this.decorateTitle,
  });
  final String title;
  final VoidCallback dismiss;
  final String dismissLabel;
  final Widget? leading;
  final Widget Function(Widget)? decorateTitle;
  @override
  double get marginTop => 0;
  @override
  double get marginBottom => 12;

  Widget _title(BuildContext context) {
    final text = Text(
      title,
      style: rs(context, RipploText.sheetTitle),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
    return decorateTitle?.call(text) ?? text;
  }

  @override
  Widget build(BuildContext context) => Row(
    children: [
      if (leading != null) ...[leading!, const SizedBox(width: 12)],
      Expanded(child: _title(context)),
      RIconBtn(
        icon: LucideIcons.x,
        size: 22,
        label: dismissLabel,
        onTap: dismiss,
        color: context.rc.text2,
      ),
    ],
  );
}

class RSheetTitle extends StatelessWidget implements Margined {
  const RSheetTitle(this.text, {super.key});

  final String text;

  @override
  double get marginTop => 4;

  @override
  double get marginBottom => 9;

  @override
  Widget build(BuildContext context) =>
      Text(text, style: rs(context, RipploText.sheetTitle));
}

class RSheetText extends StatelessWidget implements Margined {
  const RSheetText(this.text, {super.key});

  final String text;

  @override
  double get marginTop => 0;

  @override
  double get marginBottom => 12;

  @override
  Widget build(BuildContext context) =>
      Text(text, style: rs(context, RipploText.body, context.rc.text2));
}

class RSheetActions extends StatelessWidget {
  const RSheetActions({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      // Keep related actions on one line only while each has room for a label.
      final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
      final minimum =
          (96 * math.max(1.0, scale) + 24) * children.length +
          kBtnGap * (children.length - 1);
      if (children.length > 1 && bounds.maxWidth < minimum) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: gapped(children, 4, vertical: true),
        );
      }
      return Row(
        children: gapped([
          for (final w in children) Expanded(child: w),
        ], kBtnGap),
      );
    },
  );
}

class RToast extends StatelessWidget {
  const RToast({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    if (text.isEmpty) return const SizedBox.shrink();
    final c = context.rc;
    final mq = MediaQuery.of(context);
    return Positioned(
      left: 0,
      right: 0,
      bottom: mq.padding.bottom + kToastBottom,
      child: Center(
        heightFactor: 1,
        child: REnter(
          key: ValueKey(text),
          builder: (context, v, child) => Opacity(
            opacity: v,
            child: Transform.translate(
              offset: Offset(0, (1 - v) * kToastSlide),
              child: child,
            ),
          ),
          child: Semantics(
            liveRegion: true,
            container: true,
            child: Container(
              constraints: BoxConstraints(
                maxWidth: math.min(
                  mq.size.width * kToastMaxWidthFraction,
                  kToastMaxWidth,
                ),
              ),
              padding: const EdgeInsets.symmetric(
                horizontal: kToastPadX,
                vertical: kToastPadY,
              ),
              decoration: BoxDecoration(
                color: c.surface2,
                border: c.outline,
                borderRadius: BorderRadius.circular(kRadiusToast),
                boxShadow: kToastShadow,
              ),
              child: Text(
                text,
                textAlign: TextAlign.center,
                style: rs(context, RipploText.toast),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class RCenter extends StatelessWidget {
  const RCenter({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: context.rc.bg,
    child: SizedBox.expand(
      child: DefaultTextStyle(
        style: rs(context, RipploText.body),
        textAlign: TextAlign.center,
        child: Padding(
          padding: const EdgeInsets.all(kCenterPad),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: gapped(children, kCenterGap, vertical: true),
            ),
          ),
        ),
      ),
    ),
  );
}

class RCenterText extends StatelessWidget {
  const RCenterText(this.text, {super.key, this.color});

  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: kCenterTextMaxWidth),
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: rs(context, RipploText.body, color ?? context.rc.text2),
    ),
  );
}

class REmpty extends StatelessWidget {
  const REmpty(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: Padding(
      padding: const EdgeInsets.symmetric(
        vertical: kEmptyPadY,
        horizontal: kEmptyPadX,
      ),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: rs(context, RipploText.body, context.rc.text2),
      ),
    ),
  );
}

class RDevWarnRow extends StatelessWidget {
  const RDevWarnRow(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    return RRow(
      color: c.danger,
      children: [
        Lucide(LucideIcons.triangleAlert, size: kIconSize, color: c.danger),
        Expanded(
          child: Text(
            text,
            style: rs(
              context,
              RipploText.body.copyWith(fontWeight: FontWeight.w600),
              c.danger,
            ),
          ),
        ),
      ],
    );
  }
}

class RTypingDots extends StatefulWidget {
  const RTypingDots({super.key, this.freeze});

  final Duration? freeze;

  @override
  State<RTypingDots> createState() => _RTypingDotsState();
}

class _RTypingDotsState extends State<RTypingDots>
    with SingleTickerProviderStateMixin {
  static const double _period = 1.2;
  static const List<double> _delays = [0, .15, .3];

  late final Ticker _ticker = createTicker((d) {
    setState(() => _t = d.inMicroseconds / 1e6);
  });
  double _t = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final run =
        widget.freeze == null && !MediaQuery.disableAnimationsOf(context);
    if (run && !_ticker.isActive) {
      _ticker.start();
    } else if (!run && _ticker.isActive) {
      _ticker.stop();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  (double, double) _frame(double t, double delay) {
    if (t < delay) return (1, 0);
    final p = (((t - delay) % _period) / _period);
    double lerp(double a, double b, double x) =>
        a + (b - a) * Curves.easeInOut.transform(x.clamp(0, 1));
    if (p < .3) return (lerp(.3, 1, p / .3), lerp(0, -4, p / .3));
    if (p < .6) return (lerp(1, .3, (p - .3) / .3), lerp(-4, 0, (p - .3) / .3));
    return (.3, 0);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    final still = MediaQuery.disableAnimationsOf(context);
    final t = widget.freeze != null ? widget.freeze!.inMicroseconds / 1e6 : _t;
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: gapped([
        for (final d in _delays)
          Builder(
            builder: (context) {
              final (o, y) = still && widget.freeze == null
                  ? (.6, 0.0)
                  : _frame(t, d);
              return Transform.translate(
                offset: Offset(0, y),
                child: Opacity(
                  opacity: o,
                  child: Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: c.text2,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              );
            },
          ),
      ], 4),
    );
  }
}
