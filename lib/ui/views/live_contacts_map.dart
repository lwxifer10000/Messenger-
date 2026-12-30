part of 'nearby_people_view.dart';

/// Uses only authenticated, expiring positions from the direct chat channel.
/// Viewing the atlas neither starts GPS nor requests a remote map tile.
class LiveContactsMap extends StatefulWidget {
  const LiveContactsMap({
    super.key,
    required this.state,
    required this.visible,
    this.initialPeer,
    this.local,
    this.full = false,
  });
  final String? initialPeer;
  final ChatLiveSession? local;
  final bool full;
  final RipploState state;
  final bool visible;
  @override
  State<LiveContactsMap> createState() => _LiveContactsMapState();
}

class _LiveContactsMapState extends State<LiveContactsMap>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2200),
  );
  bool foreground =
      WidgetsBinding.instance.lifecycleState == null ||
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  final gps = GpsRequest();
  final positions = RadarStream();
  int generation = 0;
  final request = RouteRequest();
  final footer = ScrollController();
  void revealDirections() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !footer.hasClients || (!consent && route == null)) return;
      final end = footer.position.maxScrollExtent;
      final offset = consent ? end : math.min(end, 122.0);
      if (MediaQuery.disableAnimationsOf(context)) {
        footer.jumpTo(offset);
      } else {
        footer.animateTo(
          offset,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Timer? refresh, expiry;
  ChatPoint? own;
  String? gpsError;
  bool routeChanged = false;
  bool retryOnResume = false;
  bool locating = false, consent = false, fetching = false, failed = false;
  String? selected, selectedIdentity;
  bool needsSelection = false;
  late bool focused;
  AtlasCamera? manual, start;
  AtlasViewAngle angle = const AtlasViewAngle(), initialAngle = const AtlasViewAngle();
  Offset initialFocal = Offset.zero;
  Offset anchor = Offset.zero;
  int revision = 0;
  StreetRoute? route;
  ChatPoint? from, to;
  String? peerKey;

  @override
  void initState() {
    super.initState();
    selected = widget.initialPeer;
    focused = selected != null;
    selectedIdentity = _identity(selected);
    WidgetsBinding.instance.addObserver(this);
  }

  String? _identity(String? id) =>
      id == null || id == 'me' ? null : widget.state.contact(id)?.ik;

  @override
  void didUpdateWidget(LiveContactsMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state == widget.state &&
        oldWidget.initialPeer == widget.initialPeer) {
      return;
    }
    stopGPS();
    selected = widget.initialPeer;
    selectedIdentity = _identity(selected);
    focused = selected != null;
    needsSelection = false;
    manual = start = null;
  }

  // Check again at tap time. An expiry, withdrawal or identity change can
  // occur after the last build, before the next Flutter frame.
  SharedPin? _freshTarget(SharedPin target) {
    if (!mounted ||
        !foreground ||
        !widget.visible ||
        !TickerMode.valuesOf(context).enabled ||
        selected != target.from ||
        selectedIdentity == null ||
        selectedIdentity != _identity(selected)) {
      return null;
    }
    return livePins(
      widget.state,
      widget.state.chats,
      null,
    ).where((p) => p.from == target.from).firstOrNull;
  }

  void clearRoute() {
    request.cancel();
    revision++;
    route = null;
    from = to = null;
    peerKey = null;
    routeChanged = false;
    consent = fetching = failed = false;
  }

  ChatLiveSession? _following;
  void follow(ChatLiveSession? session) {
    if (identical(_following, session)) return;
    _following?.unfollowLocal(this);
    _following = session;
    session?.followLocal(this);
  }

  void stopGPS() {
    retryOnResume = false;
    positions.resetRetry();
    generation++;
    positions.stop();
    refresh?.cancel();
    refresh = null;
    expiry?.cancel();
    expiry = null;
    gps.cancel();
    own = null;
    locating = false;
    gpsError = null;
    clearRoute();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    setState(() {
      foreground = state == AppLifecycleState.resumed;
      if (!foreground) follow(null);
      if (!foreground && state != AppLifecycleState.inactive) stopGPS();
      if (foreground &&
          (retryOnResume || own != null || refresh != null && gpsError != null) &&
          !locating &&
          refresh?.isActive != true) {
        refresh = Timer(Duration.zero, locate);
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    follow(null);
    stopGPS();
    footer.dispose();
    pulse.dispose();
    super.dispose();
  }

  Future<void> locate() async {
    if (!widget.visible ||
        !foreground ||
        locating ||
        widget.local?.active == true) {
      return;
    }
    setState(() {
      refresh?.cancel();
      refresh = null;
      retryOnResume = false;
      locating = true;
      gpsError = null;
    });
    positions.stop();
    final request = ++generation;
    final fix = await gps.read(chatPoint: true, radar: true);
    if (!mounted || request != generation) return;
    if (fix == null) {
      setState(() => locating = false);
      return;
    }
    if (!foreground && widget.visible && widget.local?.active != true) {
      // Permission UI can briefly make Android inactive. Never start a
      // stream there. Pausing or hiding the map cancels this retry.
      setState(() {
        locating = false;
        retryOnResume = true;
      });
      return;
    }
    if (!widget.visible || widget.local?.active == true) {
      setState(stopGPS);
      return;
    }
    setState(() {
      locating = false;
      gpsError = fix.point == null ? fix.error : null;
      own = fix.point;
      expiry?.cancel();
      final retry = gps.retryDelay(gpsError);
      if (own == null) {
        if (retry != null) refresh = Timer(retry, locate);
        clearRoute();
        return;
      }
    });
    if (own == null) return;
    void watchdog() {
      expiry?.cancel();
      expiry = Timer(Duration(milliseconds: 15000 - own!.ageMs), () {
        // The expiry timer is cancelled when a new fix arrives or GPS
        // stops. It still applies while a replacement read is in flight.
        if (!mounted) return;
        // Expire the pin without bypassing a longer registration backoff.
        if (refresh?.isActive == true || locating) {
          setState(() {
            own = null;
            clearRoute();
          });
          return;
        }
        setState(stopGPS);
        locate();
      });
    }

    watchdog();
    final started = await positions.start((point) {
      if (!mounted || request != generation) return;
      if (point == null) {
        setState(() {
          stopGPS();
          gpsError = 'gpsDisabled';
        });
        return;
      }
      final previous = own;
      if (previous != null && previous.lat == point.lat && previous.lon == point.lon &&
          previous.accuracy == point.accuracy) {
        own = point;
      } else {
        setState(() => own = point);
      }
      watchdog();
    }, map: true);
    if (!mounted || request != generation) return;
    if (started) {
      positions.resetRetry();
    } else {
      refresh = Timer(positions.nextRetry(), locate);
    }
  }

  void focus(String? id) => setState(() {
    clearRoute();
    // Fit all changes the camera only. Keep the current destination.
    if (id != null) {
      selected = id;
      selectedIdentity = _identity(id);
      needsSelection = false;
    }
    focused = id != null;
    manual = start = null;
  });

  Future<void> directions(ChatPoint origin, SharedPin target) async {
    if (!mounted ||
        !consent ||
        fetching ||
        widget.state.settings.maximum ||
        !widget.visible ||
        !foreground) {
      return;
    }
    final fresh = _freshTarget(target);
    final local = widget.local;
    final current = local?.active == true ? local?.localPoint : own;
    if (fresh == null ||
        fresh.liveIdentity != target.liveIdentity ||
        current == null ||
        direction(current, fresh.point).meters <=
            (current.accuracy ?? 0) + (fresh.point.accuracy ?? 0)) {
      setState(clearRoute);
      return;
    }
    if (current.lat != origin.lat ||
        current.lon != origin.lon ||
        current.accuracy != origin.accuracy ||
        fresh.point.lat != target.point.lat ||
        fresh.point.lon != target.point.lon ||
        fresh.point.accuracy != target.point.accuracy) {
      setState(() {
        routeChanged = true;
        revealDirections();
      });
      return;
    }
    final token = ++revision;
    setState(() {
      fetching = true;
      failed = consent = false;
      peerKey = widget.state.contact(target.from)?.ik;
      from = origin;
      to = target.point;
    });
    try {
      final result = await request.driving(origin, target.point);
      if (!mounted || token != revision) return;
      setState(() {
        route = result;
        revealDirections();
        manual = null;
        focused = true;
      });
    } catch (_) {
      if (mounted && token == revision) setState(() => failed = true);
    } finally {
      if (mounted && token == revision) setState(() => fetching = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    final active =
        foreground && widget.visible && TickerMode.valuesOf(context).enabled;
    final local = widget.local;
    if ((!widget.visible || !TickerMode.valuesOf(context).enabled) &&
        (retryOnResume || locating || own != null || refresh != null || expiry != null || fetching || route != null) ||
        (local?.active == true &&
            (own != null || locating || refresh != null))) {
      stopGPS();
    }
    follow(active && local?.active == true ? local : null);
    final pins = active
        ? livePins(widget.state, widget.state.chats, null)
        : <SharedPin>[];
    final me = local?.active == true ? local?.localPoint : own;
    if (!active) {
      // Suspend rendering without interpreting a hidden view as a withdrawal.
      clearRoute();
      start = null;
      pulse.stop();
      return const SizedBox.shrink();
    }
    if (selected != null &&
        selected != 'me' &&
        (selectedIdentity != _identity(selected) ||
            !pins.any((p) => p.from == selected))) {
      // Never silently redirect directions or external actions to another peer.
      clearRoute();
      selected = selectedIdentity = null;
      needsSelection = true;
      focused = false;
      manual = start = null;
    }
    if (selected == 'me' && me == null && local?.active != true) {
      selected = null;
      needsSelection = true;
      focused = false;
      manual = start = null;
    }
    if (selected == null && !needsSelection) {
      selected = pins.firstOrNull?.from;
      selectedIdentity = _identity(selected);
    }
    final target = pins.where((p) => p.from == selected).firstOrNull;
    if (me == null ||
        target == null ||
        direction(me, target.point).meters <=
            (me.accuracy ?? 0) + (target.point.accuracy ?? 0) ||
        widget.state.settings.maximum ||
        from != null &&
            (peerKey != widget.state.contact(target.from)?.ik ||
                direction(from!, me).meters > 35 ||
                direction(to!, target.point).meters > 35)) {
      clearRoute();
    }
    final moving =
        (pins.isNotEmpty || me != null) &&
        !MediaQuery.disableAnimationsOf(context);
    if (moving && !pulse.isAnimating) pulse.repeat();
    if (!moving && pulse.isAnimating) pulse.stop();
    Offset project(ChatPoint p) => projectPoint(p.lat, p.lon);
    final points = [
      if (me != null) project(me),
      for (final pin in pins)
        if (!focused || pin.from == selected) project(pin.point),
      if (route != null) ...route!.path.map(project),
    ];
    final camera =
        manual ??
        AtlasCamera.fit(points, maxZoom: points.length == 1 ? 8.6 : 16);
    final mq = MediaQuery.of(context);
    final height = widget.full
        ? double.infinity
        : math.max(
            350.0,
            mq.size.height - mq.padding.top - RTabBar.clearance(context) - 160,
          );
    return SizedBox(
      height: height,
      child: Column(
        children: [
          if (!widget.full && local != null && local.active)
            RBtn(
              text: t('liveStop', {
                'name': widget.state.contact(local.peer)?.name ?? '',
              }),
              kind: RBtnKind.danger,
              sm: true,
              onTap: local.stop,
            ),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(22),
              child: ColoredBox(
                color: c.surface2,
                child: FutureBuilder<OfflineAtlas>(
                  future: chatAtlas,
                  initialData: cachedChatAtlas,
                  builder: (context, snapshot) {
                    if (snapshot.hasError) {
                      return Center(child: Text(t('atlasError')));
                    }
                    final atlas = snapshot.data;
                    if (atlas == null) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    return LayoutBuilder(
                      builder: (context, box) {
                        final center = box.biggest.center(Offset.zero);
                        Offset at(ChatPoint point) =>
                            center + angle.project(camera.offset(project(point)));
                        Offset flat(ChatPoint point) => center + camera.offset(project(point));
                        void zoom(double by) => setState(() {
                          manual = camera.move(Offset.zero, Offset.zero, by);
                          start = null;
                        });
                        return Stack(
                          fit: StackFit.expand,
                          children: [
                            GestureDetector(
                              key: const ValueKey('live-atlas'),
                              onLongPress: () => focus(null),
                              behavior: HitTestBehavior.opaque,
                              onScaleStart: (d) {
                                start = camera;
                                initialAngle = angle;
                                initialFocal = d.localFocalPoint - center;
                                anchor = angle.ground(initialFocal);
                              },
                              onScaleUpdate: (d) {
                                if (start != null) {
                                  setState(() {
                                    final focal = d.localFocalPoint - center;
                                    final tilt = initialAngle.pitch > 0 && d.pointerCount >= 2;
                                    if (tilt) {
                                      angle = AtlasViewAngle(
                                        initialAngle.yaw + d.rotation,
                                        (initialAngle.pitch + (initialFocal.dy - focal.dy) / 220)
                                            .clamp(.24, 1.04).toDouble(),
                                      );
                                    }
                                    final target = tilt ? Offset(focal.dx, initialFocal.dy) : focal;
                                    manual = start!.move(anchor, angle.ground(target),
                                        math.log(math.max(.01, d.scale)) / math.ln2);
                                  });
                                }
                              },
                              onDoubleTap: () => zoom(1),
                              child: RepaintBoundary(
                                child: CustomPaint(
                                  painter: AtlasPainter(
                                    atlas,
                                    camera,
                                    const [],
                                    null,
                                    null,
                                    null,
                                    c,
                                    angle: angle,
                                  ),
                                ),
                              ),
                            ),
                            if (me != null && target != null)
                              IgnorePointer(
                                child: CustomPaint(
                                  painter: _RouteLine(
                                    route?.path.map(flat).toList() ??
                                        [flat(me), flat(target.point)],
                                    c.action,
                                    route != null,
                                    camera.pixels,
                                    angle,
                                  ),
                                ),
                              ),
                            for (final pin in pins)
                              if ((Offset.zero & box.biggest)
                                  .inflate(28)
                                  .contains(at(pin.point)))
                                Positioned(
                                  key: ValueKey(pin.from),
                                  left: at(pin.point).dx - 32,
                                  top: at(pin.point).dy - 32,
                                  child: Pressable(
                                    label: pin.name,
                                    radius: 32,
                                    onTap: () => focus(pin.from),
                                    builder: (_, pressed) => SizedBox.square(
                                      dimension: 64,
                                      child: CustomPaint(
                                        painter: _LivePulse(
                                          pulse,
                                          pin.from == selected
                                              ? c.ok
                                              : c.action,
                                        ),
                                        child: Center(
                                          child: Container(
                                            padding: const EdgeInsets.all(2.5),
                                            decoration: BoxDecoration(
                                              shape: BoxShape.circle,
                                              color: pin.from == selected
                                                  ? c.ok
                                                  : c.action,
                                            ),
                                            child: Avatar(
                                              name: pin.name,
                                              photo: widget.state
                                                  .contact(pin.from)
                                                  ?.avatar,
                                              size: pressed
                                                  ? 29
                                                  : pin.from == selected
                                                  ? 37
                                                  : 30,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            if (me != null)
                              Positioned(
                                left: at(me).dx - 32,
                                top: at(me).dy - 32,
                                child: IgnorePointer(
                                  child: Semantics(
                                    label: t('mapMe'),
                                    child: SizedBox.square(
                                      key: const ValueKey('my-live-dot'),
                                      dimension: 64,
                                      child: CustomPaint(
                                        painter: _LivePulse(
                                          pulse,
                                          const Color(0xff489bff),
                                        ),
                                        child: Center(
                                          child: Container(
                                            width: 20,
                                            height: 20,
                                            decoration: BoxDecoration(
                                              shape: BoxShape.circle,
                                              color: const Color(0xff147aff),
                                              border: Border.all(
                                                width: 3,
                                                color: const Color(0xffffffff),
                                              ),
                                              boxShadow: const [
                                                BoxShadow(
                                                  color: Color(0x802080ff),
                                                  blurRadius: 10,
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            Positioned(
                              left: 10,
                              top: 10,
                              right: 10,
                              child: Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Flexible(
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 9,
                                      ),
                                      decoration: BoxDecoration(
                                        color: c.surface.withValues(alpha: .95),
                                        borderRadius: BorderRadius.circular(22),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Lucide(
                                            LucideIcons.pulse,
                                            color: pins.isEmpty
                                                ? c.text2
                                                : c.ok,
                                            size: 19,
                                          ),
                                          const SizedBox(width: 8),
                                          Flexible(
                                            child: Text(
                                              '${t("livePeople")} · ${pins.length}',
                                              style: rs(
                                                context,
                                                RipploText.rowLabel,
                                                c.text,
                                              ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Positioned(
                              left: 8,
                              bottom: 8,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: c.surface.withValues(alpha: .95),
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    for (final delta in [-1.0, 1.0])
                                      RIconBtn(
                                        label: t(
                                          delta > 0
                                              ? 'atlasZoomIn'
                                              : 'atlasZoomOut',
                                        ),
                                        onTap: () => zoom(delta),
                                        child: ExcludeSemantics(
                                          child: Text(
                                            delta > 0 ? '+' : '−',
                                            style: TextStyle(
                                              color: c.actionText,
                                              fontSize: 23,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                            Positioned(
                              right: 8,
                              bottom: 62,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (me != null || widget.local?.active != true) ...[
                                    DecoratedBox(
                                      decoration: BoxDecoration(
                                        color: c.surface.withValues(alpha: .96),
                                        shape: BoxShape.circle,
                                      ),
                                      child: Tooltip(
                                        excludeFromSemantics: true,
                                        message: t(locating ? 'gpsWaiting' : 'mapMe'),
                                        child: RIconBtn(
                                          key: const ValueKey('live-atlas-location'),
                                          label: t(locating ? 'gpsWaiting' : 'mapMe'),
                                          icon: locationPin,
                                          size: 20,
                                          color: c.actionText,
                                          spin: locating,
                                          onTap: locating ? null : () {
                                            if (me == null) {
                                              unawaited(locate());
                                            } else {
                                              setState(() {
                                                manual = AtlasCamera(project(me), camera.zoom);
                                                start = null;
                                              });
                                            }
                                          },
                                          child: locating ? SizedBox.square(
                                            dimension: 20,
                                            child: CustomPaint(painter: _GpsOrbit(c.actionText)),
                                          ) : null,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                  ],
                                  DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: c.surface.withValues(alpha: .96),
                                      borderRadius: BorderRadius.circular(20),
                                    ),
                                    child: RIconBtn(
                                      key: const ValueKey('live-atlas-dimension'),
                                      label: angle.pitch == 0 ? '3D' : '2D',
                                      onTap: () => setState(() {
                                        start = null;
                                        angle = angle.pitch == 0
                                            ? const AtlasViewAngle(0, .74)
                                            : const AtlasViewAngle();
                                      }),
                                      child: Text(angle.pitch == 0 ? '3D' : '2D',
                                        style: TextStyle(color: c.actionText, fontSize: 14,
                                          fontWeight: FontWeight.w700)),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Positioned(
                              right: 8,
                              bottom: 6,
                              child: Container(
                                color: c.bg.withValues(alpha: .85),
                                padding: const EdgeInsets.all(3),
                                child: Text(
                                  'Natural Earth · © GeoNames',
                                  style: TextStyle(fontSize: 10, color: c.text),
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    );
                  },
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: widget.full ? mq.size.height * .32 : height * .40,
            ),
            child: SingleChildScrollView(
              primary: false,
              controller: footer,
              child: _footer(context, pins, target, me),
            ),
          ),
        ],
      ),
    );
  }

  String meters(double n) =>
      n < 1000 ? '${n.round()} m' : '${(n / 1000).toStringAsFixed(2)} km';
  Widget _footer(
    BuildContext context,
    List<SharedPin> pins,
    SharedPin? target,
    ChatPoint? me,
  ) {
    final c = context.rc;
    final fix = target != null && me != null
        ? direction(me, target.point)
        : null;
    final compass = locale.value == 'ro'
        ? ['N', 'NE', 'E', 'SE', 'S', 'SV', 'V', 'NV']
        : ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];
    final uncertain =
        fix == null ||
        fix.meters <= (me?.accuracy ?? 0) + (target?.point.accuracy ?? 0);
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (pins.isEmpty)
            RHint(t('liveEmpty'))
          else
            SizedBox(
              height: 54,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: pins.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, i) {
                  final p = pins[i];
                  final on = p.from == selected;
                  return Pressable(
                    key: ValueKey('${p.from}-selector'),
                    label: p.name,
                    selected: on,
                    onTap: () => focus(p.from),
                    builder: (_, pressed) => AnimatedScale(
                      scale: pressed ? .95 : 1,
                      duration: motion(context, kMotion),
                      child: AnimatedContainer(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        duration: motion(context, kMotion),
                        decoration: BoxDecoration(
                          color: on
                              ? c.action.withValues(alpha: .14)
                              : c.surface2,
                          border: Border.all(color: on ? c.action : c.surface),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Row(
                          children: [
                            AnimatedContainer(
                              duration: motion(context, kMotion),
                              padding: const EdgeInsets.all(2),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: on ? c.action : c.surface2,
                                ),
                              ),
                              child: Avatar(
                                name: p.name,
                                photo: widget.state.contact(p.from)?.avatar,
                                size: 32,
                              ),
                            ),
                            const SizedBox(width: 8),
                            ConstrainedBox(
                              constraints: BoxConstraints(
                                maxWidth:
                                    MediaQuery.sizeOf(context).width * .45,
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Flexible(
                                    child: Text(
                                      p.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: rs(
                                        context,
                                        RipploText.rowLabel,
                                        c.text,
                                      ),
                                    ),
                                  ),
                                  Flexible(
                                    child: Text(
                                      '${_clock(p.time)} · ±${p.point.accuracy} m',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: rs(
                                        context,
                                        RipploText.sub,
                                        c.text2,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          if (fix != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
              child: Text(
                uncertain
                    ? t('mapNear')
                    : '${t("mapDirect")} · ${meters(fix.meters)} · ${compass[(fix.degrees / 45).round() % 8]} ${fix.degrees.round() % 360}°',
                style: rs(context, RipploText.rowLabel, c.text),
              ),
            ),
          if (gpsError != null) RHint(t(gpsError!)),
          if (failed) RHint(t('mapFailed')),
          if (me != null || widget.local?.active == true || target != null ||
              locating || refresh != null) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              if (widget.local?.active != true &&
                  (me != null || locating || refresh != null)) ...[
                _MapAction(
                  compact: true,
                  tracking: me != null,
                  icon: me == null ? LucideIcons.x : locationPin,
                  label: t('friendStop'),
                  onTap: () => setState(stopGPS),
                ),
                const SizedBox(width: 8),
              ],
              if (me == null && widget.local?.active != true)
                const Spacer()
              else
              Expanded(
                child: target != null &&
                          !widget.state.settings.maximum &&
                          !uncertain
                    ? _MapAction(
                        primary: true,
                        icon: LucideIcons.send,
                        busy: fetching,
                        label: t('mapRoute'),
                        onTap: fetching
                            ? null
                            : () => setState(() {
                                routeChanged = false;
                                consent = !consent;
                                if (consent) revealDirections();
                              }),
                      )
                    : Text(
                        t(
                          widget.local?.active == true
                              ? 'chatLive'
                              : 'mapLocal',
                        ),
                      ),
              ),
              if (target != null) ...[
                const SizedBox(width: 8),
                _MapAction(
                  compact: true,
                  icon: LucideIcons.foldedMap,
                  label: t('openMap'),
                  onTap: () {
                    final fresh = _freshTarget(target);
                    if (fresh != null) {
                      unawaited(fresh.point.open());
                    }
                  },
                ),
              ],
            ],
          ),
          ],
          if (consent && target != null && me != null) ...[
            if (routeChanged) RHint(t('mapChanged')),
            RHint(t('mapConsent')),
            Row(
              children: [
                Expanded(
                  child: _MapAction(
                    icon: LucideIcons.x,
                    label: t('cancel'),
                    onTap: () => setState(clearRoute),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _MapAction(
                    primary: true,
                    icon: LucideIcons.check,
                    label: t('continue'),
                    onTap: () => directions(me, target),
                  ),
                ),
              ],
            ),
          ],
          if (fetching) const LinearProgressIndicator(),
          if (route case final r?) ...[
            Text(
              '${t("mapRoad")} · ${meters(r.meters)}',
              style: rs(context, RipploText.rowLabel, c.text),
            ),
            const RHint('OSRM · © OpenStreetMap contributors'),
            for (final step in r.steps)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(
                  [
                    t(step.turn),
                    if (step.street.isNotEmpty) step.street,
                    if (step.meters > 0) meters(step.meters),
                  ].join(' · '),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _RouteLine extends CustomPainter {
  const _RouteLine(this.points, this.color, this.road, this.worldWidth, this.angle);
  final AtlasViewAngle angle;
  final double worldWidth;
  final List<Offset> points;
  final Color color;
  final bool road;
  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) return;
    final pen = Paint()
      ..color = color
      ..strokeWidth = road ? 4 : 2
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    canvas.save();
    angle.transform(canvas, size.center(Offset.zero));
    for (final part in atlasPathParts(points, worldWidth, size.width / 2)) {
      _paintPart(canvas, size, pen, part);
    }
    canvas.restore();
  }

  void _paintPart(Canvas canvas, Size size, Paint pen, List<Offset> points) {
    if (road) {
      canvas.drawPath(Path()..addPolygon(points, false), pen);
      return;
    }
    final delta = points.last - points.first;
    if (delta.distance == 0) return;
    final unit = delta / delta.distance;
    final origin = size.center(Offset.zero);
    final shift =
        ((origin - points.first).dx * unit.dx +
        (origin - points.first).dy * unit.dy);
    for (
      double d = math.max(0.0, shift - size.longestSide);
      d < math.min(shift + size.longestSide, delta.distance);
      d += 10
    ) {
      canvas.drawLine(
        points.first + unit * d,
        points.first + unit * math.min(d + 5, delta.distance),
        pen,
      );
    }
  }

  @override
  bool shouldRepaint(_RouteLine old) =>
      !listEquals(points, old.points) ||
      color != old.color ||
      road != old.road ||
      angle != old.angle || worldWidth != old.worldWidth;
}

class _LivePulse extends CustomPainter {
  _LivePulse(this.clock, this.tint) : super(repaint: clock);
  final Animation<double> clock;
  final Color tint;
  @override
  void paint(Canvas canvas, Size size) {
    for (final offset in [0.0, .5]) {
      final t = (clock.value + offset) % 1;
      canvas.drawCircle(
        size.center(Offset.zero),
        19 + 13 * t,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4 - t
          ..color = tint.withValues(alpha: .8 * (1 - t)),
      );
    }
  }

  @override
  bool shouldRepaint(_LivePulse old) => old.tint != tint || old.clock != clock;
}

/// Shared by the Contacts map and the expanded live card in chat.
class _MapAction extends StatelessWidget {
  const _MapAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.primary = false,
    this.compact = false,
    this.tracking = false,
    this.busy = false,
  });
  final LucideData icon;
  final String label;
  final VoidCallback? onTap;
  final bool primary, compact, tracking, busy;

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    final ink = primary
        ? c.onAction
        : tracking
        ? (c.light ? const Color(0xff145ac5) : const Color(0xff80bdff))
        : c.actionText;
    final base = primary
        ? c.action
        : Color.alphaBlend(
            ink.withValues(alpha: tracking ? .16 : .07),
            c.surface2,
          );
    final duration = motion(context, const Duration(milliseconds: 160));
    return Pressable(
      label: label,
      radius: 17,
      onTap: onTap,
      builder: (context, pressed) {
        final glyph = Lucide(busy ? locationPin : icon, size: 21, color: ink);
        return AnimatedScale(
          scale: pressed ? .94 : 1,
          curve: Curves.easeOutCubic,
          duration: duration,
          child: AnimatedContainer(
            duration: duration,
            width: compact ? 48 : null,
            constraints: const BoxConstraints(minHeight: 48),
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 0 : 10,
              vertical: 8,
            ),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(17),
              border: Border.all(
                color: ink.withValues(
                  alpha: pressed
                      ? .68
                      : tracking
                      ? .48
                      : .19,
                ),
              ),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color.alphaBlend(
                    ink.withValues(alpha: pressed ? .15 : .045),
                    base,
                  ),
                  base,
                ],
              ),
              boxShadow: [
                BoxShadow(
                  color: c.action.withValues(
                    alpha: primary ? (pressed ? .24 : .13) : 0,
                  ),
                  blurRadius: 10,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: ExcludeSemantics(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  AnimatedRotation(
                    turns: pressed ? -.06 : 0,
                    duration: duration,
                    child: busy
                        ? SizedBox.square(
                            dimension: 28,
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                if (duration != Duration.zero)
                                  RSpin(
                                    child: CustomPaint(
                                      size: const Size.square(28),
                                      painter: _GpsOrbit(ink),
                                    ),
                                  ),
                                glyph,
                              ],
                            ),
                          )
                        : TweenAnimationBuilder<double>(
                            key: ValueKey(icon),
                            duration: motion(
                              context,
                              const Duration(milliseconds: 360),
                            ),
                            tween: Tween(begin: 0, end: 1),
                            builder: (_, v, child) => Transform.scale(
                              scale: 1 + .18 * math.sin(math.pi * v),
                              child: child,
                            ),
                            child: glyph,
                          ),
                  ),
                  if (!compact) ...[
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        label,
                        textAlign: TextAlign.center,
                        style: rs(context, RipploText.rowLabel, ink),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _GpsOrbit extends CustomPainter {
  const _GpsOrbit(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final ring = (Offset.zero & size).deflate(1);
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.6
      ..color = color.withValues(alpha: .2);
    canvas.drawOval(ring, pen);
    for (final start in [0.0, math.pi]) {
      canvas.drawArc(ring, start, 1.35, false, pen..color = color);
    }
  }

  @override
  bool shouldRepaint(_GpsOrbit old) => old.color != color;
}
