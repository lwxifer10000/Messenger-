import 'nearby_people_view.dart' show LiveContactsMap;
import '../components/buzz_message.dart';
import '../components/chat_live_session.dart';
import '../../util/document_name.dart';
import '../../services/private_clipboard.dart';
import '../../core/media_album.dart';
import '../components/media_album_grid.dart';
import 'dart:async';
import '../components/group_call.dart';
import '../components/call_controls.dart';
import 'dart:io';
import 'package:flutter/foundation.dart' show compute;
import '../../util/mesh_thumbnail.dart';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:just_audio/just_audio.dart';
import 'package:material_ui/material_ui.dart';
import '../components/group_moderation.dart';
import 'package:record/record.dart';
import 'package:video_player/video_player.dart';

import '../../core/app_instances.dart' as api;
import '../../core/app_state.dart';
import '../../core/messenger_core.dart'
    show Core, SimplexCallStatus, reText, callSummary, buzzText, XftpPart, XftpQueue, XftpSeriesStatus;
import '../../simplex/chat.dart' show xftpLimit, SxException;
import '../../crypto/contact_card_codec.dart';
import '../../services/app_lock.dart';
import '../../services/local_notifications.dart';
import '../../translations.dart';
import '../../data/attachment_file_cache.dart';
import '../../data/app_database.dart' show HistoryCursor, HistorySlice;
import '../ui_request_state.dart';
import '../components/location_sheet.dart';
import '../components/radar.dart' show direction;
import '../components/composer_panel.dart';
import '../components/message_receipt.dart';
import '../components/session_key_badge.dart';
import '../components/contact_internet.dart' show routeName;
import '../components/chat_document.dart';
import '../components/chat_links.dart';
import '../../services/chat_links.dart';
import '../components/chat_video.dart';
import '../components/chat_media_viewer.dart';
import '../components/chat_tools.dart';
import '../shared_widgets.dart';
import '../../util/js_compat.dart' as js;

import '../../core/reactions.dart'
    show quickReactions, clearReaction, isPaletteEmoji;
import '../components/animated_symbol.dart';
part 'message_actions.dart';

const TextLeadingDistribution _even = TextLeadingDistribution.even;
const int _maxStaged = 10;
const int _waveBars = 40;
const double _swipe = 44;

Widget _u(double dy, Widget w) =>
    Transform.translate(offset: Offset(0, -dy), child: w);

TextStyle _s(
  BuildContext cx,
  double size,
  Color color, {
  FontWeight? w,
  double h = 1.4,
}) => rs(
  cx,
  TextStyle(
    fontSize: size,
    height: h,
    fontWeight: w,
    leadingDistribution: _even,
  ),
  color,
);

const List<String> _enDays = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];
const List<String> _enMonths = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];
const List<String> _roDays = [
  'luni',
  'marți',
  'miercuri',
  'joi',
  'vineri',
  'sâmbătă',
  'duminică',
];
const List<String> _roMonths = [
  'ianuarie',
  'februarie',
  'martie',
  'aprilie',
  'mai',
  'iunie',
  'iulie',
  'august',
  'septembrie',
  'octombrie',
  'noiembrie',
  'decembrie',
];

String _p2(int n) => n.toString().padLeft(2, '0');

String dayLabel(int ts) {
  final d = DateTime.fromMillisecondsSinceEpoch(ts);
  return locale.value == 'ro'
      ? '${_roDays[d.weekday - 1]}, ${d.day} ${_roMonths[d.month - 1]}'
      : '${_enDays[d.weekday - 1]}, ${_enMonths[d.month - 1]} ${d.day}';
}

String timeLabel(int ts) {
  final d = DateTime.fromMillisecondsSinceEpoch(ts);
  if (locale.value == 'ro') return '${_p2(d.hour)}:${_p2(d.minute)}';
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  return '${_p2(h)}:${_p2(d.minute)} ${d.hour < 12 ? 'AM' : 'PM'}';
}

bool _sameDay(int a, int b) {
  final x = DateTime.fromMillisecondsSinceEpoch(a);
  final y = DateTime.fromMillisecondsSinceEpoch(b);
  return x.year == y.year && x.month == y.month && x.day == y.day;
}

String dur(num? s) {
  final v = s ?? 0;
  return '${(v / 60).floor()}:${_p2((v % 60).round())}';
}

List<double> voiceBars(Msg m) {
  final wave = m.att?.wave;
  if (wave != null && wave.isNotEmpty) {
    return [
      for (final v in wave) 4 + ((v as num) / 255 * 22).round().toDouble(),
    ];
  }
  final units = m.id.codeUnits;
  return [
    for (var i = 0; i < units.length; i++)
      6 + ((units[i] * (i + 3)) % 18).toDouble(),
  ].take(28).toList();
}

({double? peak, List<int>? wave}) summarizeSamples(List<double> samples) {
  if (samples.isEmpty) return (peak: null, wave: null);
  final peak = samples.reduce(math.max);
  final size = samples.length / _waveBars;
  final step = math.max(size, 1);
  final wave = List<int>.generate(math.min(_waveBars, samples.length), (i) {
    final start = (i * step).floor();
    final end = math.min(
      math.max(((i + 1) * step).floor(), start + 1),
      samples.length,
    );
    final part = samples.sublist(start, end);
    return (part.reduce(math.max) / (peak == 0 ? 1 : peak) * 255).round();
  });
  return (peak: peak, wave: wave);
}

class StagedMedia {
  StagedMedia({
    this.galleryCache = false,
    this.inlineToken,
    this.fileSize,
    this.bytes,
    this.path,
    this.name,
    required this.kind,
    required this.type,
  });

  final Uint8List? bytes;
  final String? path;
  final String? name;
  final String kind;
  final String type;

  final bool galleryCache;
  final String? inlineToken;
  final int? fileSize;
  void release() {
    if (inlineToken != null) {
      unawaited(
        ChatDocuments.channel.invokeMethod<void>('releaseDocument', {
          'token': inlineToken,
        }),
      );
    }
    if (galleryCache) unawaited(deleteMedia(path));
  }

  Future<Uint8List> read() async {
    if (bytes != null) return bytes!;
    if (inlineToken != null) {
      final data = await ChatDocuments.channel.invokeMethod<Uint8List>(
        'readDocument',
        {'token': inlineToken},
      );
      if (data == null || data.length > api.maxFile) {
        throw const FormatException();
      }
      return data;
    }
    final file = File(path!);
    if (await file.length() > api.maxFile) {
      throw PlatformException(code: 'too_big');
    }
    return file.readAsBytes();
  }
}

class ChatView extends StatefulWidget {
  const ChatView({
    super.key,
    required this.id,
    this.state,
    this.onBack,
    this.onOpenContact,
    this.live = true,
    this.initialText = '',
    this.typingFreeze,
    this.videoPreviews,
    this.callCore,
    this.lock,
  });

  final String id;
  final RipploState? state;
  final VoidCallback? onBack;
  final void Function(String id)? onOpenContact;
  final bool live;
  final VideoPreviewPool? videoPreviews;
  final String initialText;
  final Duration? typingFreeze;
  final Core? callCore;
  final AppLock? lock;

  @override
  State<ChatView> createState() => ChatViewState();
}

class SwipeDrag {
  SwipeDrag(this.m, this.x, this.y);

  final Msg m;
  final double x;
  final double y;
  bool locked = false;
}

// Preserve the position of a visible message when reaction rows higher up
// change height. Correct the offset during layout, before painting a frame.
class _HistoryPhysics extends ScrollPhysics {
  const _HistoryPhysics(this.readingOffset, {super.parent});
  final double? Function() readingOffset;

  @override
  _HistoryPhysics applyTo(ScrollPhysics? ancestor) =>
      _HistoryPhysics(readingOffset, parent: buildParent(ancestor));

  @override
  double adjustPositionForNewDimensions({
    required ScrollMetrics oldPosition,
    required ScrollMetrics newPosition,
    required bool isScrolling,
    required double velocity,
  }) {
    if (!isScrolling &&
        velocity == 0 &&
        oldPosition.viewportDimension == newPosition.viewportDimension &&
        !newPosition.outOfRange) {
      final offset = readingOffset();
      if (offset != null) {
        return offset
            .clamp(newPosition.minScrollExtent, newPosition.maxScrollExtent)
            .toDouble();
      }
    }
    return super.adjustPositionForNewDimensions(
      oldPosition: oldPosition,
      newPosition: newPosition,
      isScrolling: isScrolling,
      velocity: velocity,
    );
  }
}

class ChatViewState extends State<ChatView> {
  late final RipploState st = widget.state ?? api.state;
  final TextEditingController text = TextEditingController();
  final FocusNode focus = FocusNode();
  int historyLimit = 50;
  final ScrollController scroll = ScrollController();
  final Map<String, GlobalKey> keys = {};
  final ImagePicker picker = ImagePicker();

  Msg? replyTo;
  Msg? _actionMessage;
  String? _reactionFilter;
  final _selected = <String>{};
  final _originals = <String, Msg>{};
  final _reactions = <String, Map<String, Msg>>{};
  void _editActions(VoidCallback change) => setState(change);
  final _expandedAlbums = <String>{};
  final _albumLastTiles = <String, GlobalKey>{};
  final _albumHosts = <String, String>{};
  List<StagedMedia> staged = [];
  Msg? viewer;
  List<Msg>? _viewingAlbum;

  void _closeViewer() {
    viewer = null;
    _viewingAlbum = null;
  }

  String? tool;
  bool _dialVideo = false;
  bool get canShowCallRoutes =>
      (Platform.isAndroid || widget.callCore != null) &&
      !isGroup &&
      contact != null &&
      contact?.request == null;

  Core get _callCore => widget.callCore ?? api.core;

  String query = '';
  Timer? _draftSave;
  String lastDraft = '';
  void _saveDraft() {
    final c = chat;
    if (widget.live && c != null) fire(api.core.persistChat(c));
  }

  Future<void> _option(String key, {String? mode}) async {
    final c = chat;
    if (c == null) return;
    final old = c[key];
    final value = mode ?? (old != true);
    if (old == value) return;
    c[key] = value;
    if (!widget.live) return;
    try {
      await api.core.persistChat(c);
    } catch (_) {
      if (c[key] == value) c.put(key, old);
      toast(t('saveFailed'));
    }
  }

  Timer? _searchTimer;
  int _searchVersion = 0;
  List<Msg> _results = const [];

  // Merge live updates with bounded matches from the encrypted history.
  List<Msg> get _catalog {
    if (_results.isEmpty) return msgs;
    final byId = <String, Msg>{
      for (final m in _results)
        if (_cursor?.contains(m.id) == true &&
            chat?.change(m.id)?['op'] != 'hide')
          m.id: _display(m),
      for (final m in msgs) m.id: m,
    };
    return byId.values.toList()..sort((a, b) => a.ts.compareTo(b.ts));
  }

  String _searchLabel(String? text, Object? attachment) {
    final name = attachment is Map ? attachment['name'] : null;
    final body = text != null && meshPixels(text) == null ? text : '';
    return [if (body.isNotEmpty) body, if (name is String && name != body) name].join(' · ');
  }

  void _scanTool() {
    _searchTimer?.cancel();
    _results = const [];
    final ticket = ++_searchVersion;
    final cursor = _cursor;
    final shared = tool == 'shared';
    if (cursor == null || (!shared && (tool != 'search' || query.isEmpty))) {
      return;
    }
    bool current() => mounted && ticket == _searchVersion && !cursor.closed;
    _searchTimer = Timer(Duration(milliseconds: shared ? 0 : 240), () async {
      try {
        final rows = await cursor.matches(
          (r) {
            if (r['unsent'] == true || r['reaction'] != null) return false;
            final change = chat?.change(r['id'] as String);
            if (change?['op'] == 'hide') return false;
            final text = (change?['value'] ?? r['text']) as String?;
            if (shared) {
              return r['from'] != 'system' &&
                  (r['att'] != null || ChatLink.scan(text ?? '').isNotEmpty);
            }
            return _searchLabel(text, r['att']).toLowerCase().contains(query);
          },
          shared ? sharedLimit + 1 : 40,
          current: current,
        );
        if (current()) {
          setState(() => _results = [for (final r in rows) Msg(st.map(r))]);
        }
      } catch (_) {
        if (current()) toast(t('historyFailed'));
      }
    });
  }

  int sharedLimit = 30;

  Widget _sharedSheet() {
    final items = _catalog.reversed
        .where(
          (m) =>
              m.from != 'system' &&
              !m.unsent &&
              (m.att != null || ChatLink.scan(m.text ?? '').isNotEmpty),
        )
        .take(sharedLimit + 1)
        .toList();
    return RSheet(
      label: t('sharedItems'),
      onDismiss: () => showTool(null),
      children: [
        RActionHeader(t('sharedItems'), () => showTool(null), t('close')),
        if (items.isEmpty)
          REmpty(t('sharedEmpty'))
        else
          RCard(
            children: [
              for (final m in items.take(sharedLimit))
                REntry(
                  switch (m.att?.kind) {
                    'video' => LucideIcons.play,
                    'file' => fileIcon,
                    'voice' => LucideIcons.mic,
                    null => LucideIcons.externalLink,
                    _ => LucideIcons.picture,
                  },
                  m.att == null
                      ? ChatLink.scan(m.text!).first.link.uri.host
                      : kindLabel(m.att?.kind),
                  subtitle: RHint('${authorOf(m)} · ${timeLabel(m.ts)}'),
                  opens: true,
                  onTap: () {
                    showTool(null);
                    jump(m.id);
                  },
                ),
            ],
          ),
        if (items.length > sharedLimit)
          RBtn(
            text: t('olderMessages'),
            kind: RBtnKind.ghost,
            onTap: () => setState(() {
              sharedLimit += 30;
              _scanTool();
            }),
          ),
      ],
    );
  }

  Widget _searchSheet() {
    final results = query.isEmpty
        ? const <Msg>[]
        : _catalog.reversed
              .where(
                (m) =>
                    !m.unsent &&
                    !_isReaction(m) &&
                    _searchLabel(m.text, m.att).toLowerCase().contains(query),
              )
              .take(40)
              .toList();
    return RSheet(
      label: t('search'),
      onDismiss: () => showTool(null),
      children: [
        RField(
          search: true,
          compactSearch: true,
          hint: t('search'),
          label: t('search'),
          textInputAction: TextInputAction.search,
          onCloseSearch: () => showTool(null),
          onChanged: (v) => setState(() {
            query = v.trim().toLowerCase();
            _scanTool();
          }),
        ),
        if (chat != null && query.isEmpty)
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: motion(context, kMotion),
            curve: kMotionCurve,
            builder: (_, value, child) => Transform.translate(
              offset: Offset(0, 5 * (1 - value)),
              child: Opacity(opacity: value, child: child),
            ),
            child: ChatActions(chat!, _option),
          ),
        if (query.isNotEmpty) ...[
          RSection(
            '${t("searchResults")} · ${results.length == 40 ? "40+" : results.length}',
          ),
          for (final m in results)
            RListRow(
              onTap: () {
                showTool(null);
                jump(m.id);
              },
              children: [
                Expanded(
                  child: Text(
                    isGroup && m.from != 'system'
                        ? '${authorOf(m)} · ${_searchLabel(m.text, m.att)}'
                        : _searchLabel(m.text, m.att),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: rs(context, RipploText.body),
                  ),
                ),
                Text(
                  timeLabel(m.ts),
                  style: rs(context, RipploText.sub, context.rc.text2),
                ),
              ],
            ),
        ],
      ],
    );
  }

  ChatLiveSession? get _liveSession {
    final session = ChatLiveSession.of(st);
    return session?.peer == id ? session : null;
  }

  bool _onTop = true;
  bool _animateReceipts = WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  bool get _locationAllowed =>
      mounted &&
      _onTop &&
      widget.live &&
      !isGroup &&
      widget.lock?.locked != true &&
      !st.lockedCall &&
      st.call == null &&
      !st.devCrypto &&
      _callCore.canSharePosition(id);

  void _startLocation(int minutes, String? identity) {
    if (ChatLiveSession.of(st) != null) {
      toast(t('liveBusy'));
      return;
    }
    if (identity == null || identity != contact?.ik || !_locationAllowed) {
      toast(t('liveUnavailable'));
      return;
    }
    final peer = id, core = _callCore;
    final owner = st.profile?.ripploId;
    late final ChatLiveSession session;
    session = ChatLiveSession(
      hasRoute: () => core.hasPositionRoute(peer),
      state: st,
      peer: peer,
      now: () => js.now(),
      allowed: () =>
          core.state.profile?.ripploId == owner &&
          !core.state.devCrypto &&
          core.state.contact(peer)?.ik == identity &&
          core.canSharePosition(peer),
      failed: (key) {
        toast(t(key));
      },
      publish: (point, valid) => core.sharePosition(
        peer,
        identity,
        active: valid,
        timestamp: point == null ? js.now() : session.lastFix,
        onConfirmed: () {
          if (point != null && valid()) session.confirmed = true;
        },
        point: point == null
            ? null
            : (lat: point.lat, lon: point.lon, accuracy: point.accuracy!),
      ),
    );
    session.start(minutes);
    showTool(null);
  }

  Widget _sharingBar(ChatLiveSession session) => ListenableBuilder(
    listenable: session,
    builder: (context, _) {
      if (!session.active) return const SizedBox.shrink();
      final left = session.remaining;
      String digits(int n) => n.toString().padLeft(2, '0');
      final time = left == null
          ? '∞'
          : '${left >= 3600 ? "${left ~/ 3600}:" : ""}${digits(left ~/ 60 % 60)}:${digits(left % 60)}';
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            Lucide(LucideIcons.pulse, color: context.rc.ok),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                t(
                  !session.ready
                      ? 'chatLiveWaiting'
                      : session.confirmed
                      ? 'chatLive'
                      : 'chatLiveUnconfirmed',
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Text(
              time,
              style: rs(context, RipploText.rowLabel, context.rc.actionText),
            ),
            const SizedBox(width: 6),
            RBtn(
              text: t('chatLiveStop'),
              kind: RBtnKind.danger,
              sm: true,
              onTap: session.stop,
            ),
          ],
        ),
      );
    },
  );

  void showTool(String? value) {
    if (!const {
      'message',
      'reactionDetails',
      'reactionPicker',
      'messageInfo',
      'deleteMessage',
      'forward',
    }.contains(value)) {
      _actionMessage = null;
    }
    if (value == 'search') query = '';
    if (value == 'shared') sharedLimit = 30;
    if (value != 'xftpConfirm') _cancelXftp();
    focus.unfocus();
    setState(() {
      choosingAttachment = false;
      tool = value;
      _scanTool();
    });
  }

  bool choosingAttachment = false;

  void _togglePanel() {
    focus.unfocus();
    final nearEnd = scroll.hasClients && scroll.position.extentAfter < 48;
    setState(() => choosingAttachment = !choosingAttachment);
    if (nearEnd) _toBottom();
  }

  void _closePanel() {
    if (choosingAttachment) setState(() => choosingAttachment = false);
  }

  bool get _hasOverlay =>
      _selected.isNotEmpty || tool != null || choosingAttachment || rec;

  void _dismissComposer() {
    if (tool != null) {
      showTool(null);
    } else if (_selected.isNotEmpty) {
      setState(_selected.clear);
    } else if (rec) {
      fire(stopRec(true));
    } else {
      _closePanel();
    }
  }

  String? shown;
  String? flashId;
  int flashSeq = 0;
  Msg? _voice;
  String? get playing => _voice?.id;
  int _audioRevision = 0;
  AudioPlayer? audio;
  String? audioFile;

  SwipeDrag? drag;
  bool swiped = false;
  Timer? _flashTimer, _swipeReset;
  String? offsetId;
  double offsetX = 0;
  bool offsetRest = true;

  bool rec = false;
  int recSec = 0;
  List<int> liveBars = [];
  final List<double> samples = [];
  AudioRecorder? recorder;
  String? recPath;
  int startedAt = 0;
  Timer? tick;
  StreamSubscription<Amplitude>? amp;

  // Incoming reactions are metadata. Updating a bubble must not jump away
  // from a message being read further up the history.
  String? _lastMessage;
  String? get _latestMessageId =>
      msgs.reversed.where((m) => !_isReaction(m)).firstOrNull?.id;
  int lastTypers = 0;

  String get id => widget.id;
  Chat? get chat {
    for (final c in st.chats) {
      if (c.id == id) return c;
    }
    return null;
  }

  Contact? get contact => st.contact(id);
  bool get isGroup => chat?.type == 'group';
  String get name {
    final a = chat?.name ?? '';
    return a.isNotEmpty ? a : (contact?.name ?? '');
  }

  bool get mediaLocked {
    final c = contact;
    return !isGroup && c != null && c.addedVia != 'incoming' && !c.cardAck;
  }

  bool get canCall {
    final c = contact;
    return !isGroup &&
        c != null &&
        !js.truthy(c.request) &&
        (c.addedVia != 'incoming' || js.truthy(c.cardSent));
  }

  Timer? _muteTimer;
  void _checkMute() {
    _muteTimer?.cancel();
    final g = chat;
    if (g == null || g['muteUntil'] is! Map) return;
    final time = DateTime.now().millisecondsSinceEpoch;
    if ((g['muteUntil'] as Map).values.any((v) => v is int && v > time)) {
      _muteTimer = Timer(const Duration(seconds: 1), () {
        if (mounted) {
          setState(() {});
          _checkMute();
        }
      });
    }
  }

  // Keep the original encrypted message intact for receipts and retransmission.
  final _edits = Expando<Msg>();
  Msg _display(Msg m) {
    final e = chat?.change(m.id);
    if (e == null ||
        e['op'] != 'edit' ||
        m.att != null ||
        m['reaction'] != null) {
      return m;
    }
    final old = _edits[m.m];
    if (old != null &&
        old.text == e['value'] &&
        old.status == m.status &&
        old.delivered == m.delivered) {
      return old;
    }
    return _edits[m.m] = Msg(st.map({...m, 'text': e['value']}));
  }

  List<Msg> get msgs {
    final rows = st.msgs(id) ?? const <Msg>[];
    final g = chat;
    if (g == null || g['groupChanges'] == null) return rows;
    return [
      for (final m in rows)
        if (g.change(m.id)?['op'] != 'hide') _display(m),
    ];
  }

  List<Object?> get typers => (st.typing[id] as List<Object?>?) ?? const [];

  @override
  void initState() {
    super.initState();
    _checkMute();
    lastDraft = chat?['draft'] as String? ?? '';
    text.text = widget.initialText.isEmpty ? lastDraft : widget.initialText;
    text.addListener(_onText);
    st.addListener(_onState);
    locale.addListener(_onState);
    _lastMessage = _latestMessageId;
    _lastRow = msgs.lastOrNull?.id;
    lastTypers = typers.length;
    _toBottom();
    if (widget.live) {
      widget.lock?.addListener(_lockChanged);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _onTop && !isGroup && widget.lock?.locked != true &&
            !st.lockedCall && contact?.identityVerified == true &&
            _callCore.dbOrNull != null && _callCore.mobile.supported) {
          fire(_callCore.mobile.prepareCallRoute(id));
        }
      });
      ui.addListener(_refreshVisibility);
      _lifecycle = AppLifecycleListener(
        onResume: _refreshVisibility,
        onStateChange: (state) {
          if (mounted && _animateReceipts != (state == AppLifecycleState.resumed)) {
            setState(() => _animateReceipts = state == AppLifecycleState.resumed);
          }
        },
        onHide: () {
          _interruptVoice();
        },
      );
      final target = ui.searchTarget;
      ui.searchTarget = null;
      fire(_open(around: target?.chat == id ? target?.message : null));
    }
  }

  void fire(Future<void> f) => js.fire(f);

  AppLifecycleListener? _lifecycle;
  bool _historyReady = false;

  late final _storage = api.core.db;
  HistoryCursor? _cursor;
  HistorySlice? _window;
  bool _pageBusy = false;
  bool _pageError = false;
  (String, String)? _absentAttachment;
  int _revision = 0;

  Future<void> _open({String? before, String? after, String? around}) async {
    final rev = ++_revision;
    bool current() => mounted && rev == _revision;
    _pageBusy = true;
    try {
      final cursor = _cursor ?? await _storage.history(id, current: current);
      if (!current()) {
        if (!identical(cursor, _cursor)) cursor.close();
        return;
      }
      _cursor = cursor;
      final page = await api.core.showHistory(
        cursor,
        before: before,
        after: after,
        around: around,
        current: current,
        keep: {
          ..._selected,
          ?replyTo?.id,
          ?viewer?.id,
          for (final m in _viewingAlbum ?? const <Msg>[]) m.id,
          ?_voice?.id,
          ?_actionMessage?.id,
        },
      );
      if (!current() || page == null) return;
      // A gallery deep link can point at an otherwise complete message
      // whose inline file is absent. Probe this target alone. Never infer
      // absence from storage errors, or mark the persisted message here.
      if (around != null) {
        final item = msgs.where((m) => m.id == around).firstOrNull;
        final blob = item?.att?.attId;
        if (item != null && item.from == id && blob != null &&
            !item.unsent && item.status == 'received' && item.att?.bytes == null &&
            item['localFile'] == null && item['deliveryRoute'] != 'xftp') {
          try {
            final present = await _storage.has('blobs', blob);
            if (!current()) return;
            _absentAttachment = present ? null : (around, blob);
          } catch (_) {
            if (!current()) return;
            _absentAttachment = null;
          }
        }
      }
      // Do not retain a second, non-observable copy of plaintext rows.
      page.rows.clear();
      setState(() {
        _window = page;
        if (!_historyReady && tool != null) _scanTool();
        _historyReady = true;
        _pageError = false;
        _reading = null;
        pinned = before == null && after == null && around == null;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!current() || !scroll.hasClients) return;
        if (around != null && page.ids.contains(around)) {
          jump(around);
        } else if (after != null) {
          scroll.jumpTo(0);
        } else {
          _jump();
        }
      });
    } catch (e) {
      if (current()) {
        setState(() => _pageError = true);
        if (_historyReady) toast(t('historyFailed'));
      }
    } finally {
      if (current()) _pageBusy = false;
    }
  }

  List<Msg> _renderWindow(List<Msg> visible) {
    final page = _window;
    if (page == null) return visible;
    final rows = visible
        .where(
          (m) =>
              page.ids.contains(m.id) ||
              (!page.later && _cursor!.arrivedSince(m.id, page.through)),
        )
        .toList();
    // Compact bursts of new traffic outside the paint phase.
    if (rows.length > HistoryCursor.size + 32 &&
        !_pageBusy &&
        !_compacting &&
        pinned) {
      _compacting = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _compacting = false;
        if (mounted && !_pageBusy && pinned && _window == page) fire(_open());
      });
    }
    return rows;
  }

  bool _compacting = false;

  void _lockChanged() {
    _refreshVisibility();
    // Remount the session indicator on unlock even without unread messages.
    if (mounted) setState(() {});
  }

  void _refreshVisibility() {
    if (widget.lock?.locked == true) {
      _xfQueue?.interrupt();
      _interruptVoice();
      if (mounted &&
          (tool == 'xftpConfirm' || tool == 'location' || choosingAttachment)) {
        _cancelXftp();
        setState(() {
          choosingAttachment = false;
          tool = null;
        });
      }
      if (mounted && (_actionMessage != null || _selected.isNotEmpty)) {
        setState(() {
          _actionMessage = null;
          _selected.clear();
          tool = null;
        });
      }
      if (_voice != null || audio != null) fire(stopAudio());
      if (mounted && viewer != null) setState(_closeViewer);
    }
    if (mounted &&
        ((chat?.unread ?? 0) > 0 ||
            chat?['unseenIds'] != null ||
            api.core.documents.current?.peer == id)) {
      setState(() {});
    }
  }

  bool get _canRead => _readContext && viewer == null;
  bool get _readContext =>
      Notifications.foreground() &&
      widget.lock?.locked != true &&
      !st.lockedCall &&
      st.call == null &&
      !ui.hasSheet &&
      tool == null;

  bool _readScheduled = false;

  void _readAfterFrame(BuildContext context) {
    // Listen for the top route changing even while this chat stays mounted.
    if (ModalRoute.isCurrentOf(context) == false ||
        !_historyReady ||
        !_canRead ||
        _readScheduled ||
        ((chat?.unread ?? 0) == 0 && chat?['unseenIds'] == null)) {
      return;
    }
    _readScheduled = true;
    final unread = chat!.unread;
    final page = _window;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _readScheduled = false;
      if (!mounted ||
          !_canRead ||
          _window != page ||
          _pageBusy ||
          ModalRoute.isCurrentOf(context) == false ||
          !scroll.hasClients ||
          scroll.position.isScrollingNotifier.value) {
        return;
      }
      if (chat?.unread != unread) {
        // Another message arrived during layout. Re-evaluate visibility
        // after that frame instead of losing the pending read.
        _readAfterFrame(context);
        WidgetsBinding.instance.ensureVisualUpdate();
        return;
      }
      final atEnd = page?.later != true && scroll.position.extentAfter < 2;
      final visible = <String>{};
      if (chat?['unseenIds'] != null) {
        for (final entry in _viewportRows(_albumLastTiles)) {
          visible.add(entry.id);
        }
        for (final entry in _viewportRows()) {
          // The host key covers the entire album. It is not evidence that
          // the last item (possibly behind the +N overlay) was visible.
          if (_albumHosts[entry.id] != entry.id) visible.add(entry.id);
          final series = _xfCards[entry.id];
          if (series != null && !_xfExpanded.contains(entry.id)) {
            visible.addAll(series.map((m) => m.id));
          }
        }
      }
      if (atEnd || visible.isNotEmpty) {
        api.markRead(id, visibleIds: visible, clearUnread: atEnd);
      }
    });
  }

  void _onText() {
    if (mounted) setState(() {});
    if (!widget.live || text.text == lastDraft || chat == null) return;
    lastDraft = text.text;
    chat!.put('draft', lastDraft.isEmpty ? null : lastDraft);
    _draftSave?.cancel();
    _draftSave = Timer(const Duration(milliseconds: 500), _saveDraft);
  }

  void _onState() {
    final queue = _xfQueue;
    if (queue != null && !queue.active) {
      if (st.call != null || st.lockedCall || widget.lock?.locked == true) {
        queue.interrupt();
      } else {
        queue.stop();
      }
    }
    _checkMute();
    if (_selected.isNotEmpty) _selected.retainAll(msgs.map((m) => m.id));
    if (_actionMessage != null &&
        (_actionMessage?.unsent != false || !msgs.contains(_actionMessage))) {
      tool = null;
      _actionMessage = null;
    }
    if (!mounted) return;
    if (viewer case final m? when m.unsent || m.att == null) _closeViewer();
    if (_viewingAlbum case final album?) {
      final current = msgs;
      if (album.any(
        (m) =>
            m.unsent ||
            m.att == null ||
            m.attachmentMissing ||
            !current.contains(m),
      )) {
        _closeViewer();
      }
    }
    if (st.call != null ||
        st.lockedCall ||
        (!_mayPost && (rec || _startingVoice))) {
      _interruptVoice();
    }
    if (_voice?.unsent == true) {
      fire(stopAudio());
    }
    final latest = _latestMessageId;
    final k = typers.length;
    final tail = msgs.lastOrNull?.id;
    if (latest != _lastMessage) {
      _lastMessage = latest;
      final page = _window;
      if (!_pageBusy &&
          page != null &&
          page.later &&
          latest != null &&
          _cursor!.arrivedSince(latest, page.through) &&
          msgs.any((m) => m.id == latest && m.from == 'me')) {
        fire(_open());
      } else if (!_pageBusy && _window?.later != true) {
        _reading = null;
        _toBottom();
      }
    } else if (tail != _lastRow) {
      _rememberReadingPosition();
    }
    _lastRow = tail;
    if (k != lastTypers) {
      if (pinned && k > lastTypers) _toBottom();
      lastTypers = k;
    }
    setState(() {});
  }

  final _historyBody = GlobalKey();
  ({GlobalKey key, double top})? _reading;
  String? _lastRow;

  double? _readingOffset() {
    final anchor = _reading;
    if (pinned || anchor == null) return null;
    final body = _historyBody.currentContext?.findRenderObject();
    final box = anchor.key.currentContext?.findRenderObject();
    if (body is! RenderBox || box is! RenderBox || !box.attached) return null;
    return box.localToGlobal(Offset.zero, ancestor: body).dy - anchor.top;
  }

  void _rememberReadingPosition() {
    if (pinned ||
        !scroll.hasClients ||
        scroll.position.isScrollingNotifier.value) {
      return;
    }
    _reading = null;
    for (final entry in _viewportRows()) {
      if (_reading == null || entry.top < _reading!.top) {
        _reading = (key: entry.key, top: entry.top);
      }
    }
  }

  Iterable<({String id, GlobalKey key, double top})> _viewportRows([
    Map<String, GlobalKey>? tiles,
  ]) sync* {
    final body = _historyBody.currentContext?.findRenderObject();
    if (body is! RenderBox || !body.attached || !body.hasSize) return;
    final height = scroll.position.viewportDimension;
    for (final entry in (tiles ?? keys).entries) {
      final box = entry.value.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final top =
          box.localToGlobal(Offset.zero, ancestor: body).dy - scroll.offset;
      if (top < height && top + box.size.height > 0) {
        yield (id: entry.key, key: entry.value, top: top);
      }
    }
  }

  bool pinned = true;
  double lastViewport = 0;
  double lastExtent = 0;

  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0) return false;
    if (n is ScrollStartNotification) _reading = null;
    if (widget.live && n is ScrollEndNotification) _readAfterFrame(context);
    if (n is ScrollUpdateNotification || n is ScrollEndNotification) {
      pinned = n.metrics.extentAfter < 2;
    }
    return false;
  }

  bool _onMetrics(ScrollMetricsNotification n) {
    if (n.depth != 0) return false;
    final m = n.metrics;
    if (lastViewport != m.viewportDimension) _reading = null;
    if (pinned &&
        m.viewportDimension == lastViewport &&
        m.maxScrollExtent > lastExtent + .5) {
      _jump();
    }
    lastViewport = m.viewportDimension;
    lastExtent = m.maxScrollExtent;
    return false;
  }

  void _jump() {
    if (mounted && scroll.hasClients) {
      scroll.jumpTo(scroll.position.maxScrollExtent);
    }
  }

  void _toBottom() {
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => _jump())
      ..scheduleFrame();
  }

  @override
  void dispose() {
    _muteTimer?.cancel();
    _xfQueue?.stop();
    _cancelXftp();
    for (final item in staged) {
      item.release();
    }
    _holdTimer?.cancel();
    _lifecycle?.dispose();
    widget.lock?.removeListener(_lockChanged);
    ui.removeListener(_refreshVisibility);
    st.removeListener(_onState);
    locale.removeListener(_onState);
    _revision++;
    _searchTimer?.cancel();
    final cursor = _cursor;
    if (cursor != null) {
      if (identical(api.core.dbOrNull, _storage)) {
        api.core.releaseHistory(cursor);
      } else {
        cursor.close();
      }
    }
    if (_draftSave?.isActive == true) {
      _draftSave!.cancel();
      _saveDraft();
    }
    text.removeListener(_onText);
    text.dispose();
    focus.dispose();
    scroll.dispose();
    _flashTimer?.cancel();
    _swipeReset?.cancel();
    if (recorder != null) fire(_finishRecording(true));
    _audioRevision++;
    final a = audio;
    final f = audioFile;
    if (a != null) fire(a.dispose());
    fire(deleteMedia(f));
    super.dispose();
  }

  void replyToMessage(Msg m) => setState(() => replyTo = m);

  void stageMedia(List<StagedMedia> items) =>
      setState(() => staged = [...staged, ...items]);

  void fail(Object e) {
    if (e is RipploError) {
      toast(
        e.code == 'privateMediaError'
            ? t('privateMediaError')
            : e.code == 'media_locked'
            ? t('err_media_locked')
            : e.message,
      );
    } else {
      toast('$e');
    }
  }

  Neighbor? _neighborHit() {
    final cid = id;
    final known = contact?['node'] as String?;
    final node = widget.live || contact?.ik != null ? _safeNode(cid) : null;
    for (final x in st.neighbors) {
      final card = x['card'];
      final xn = x['node'];
      if ((card is Map && card['id'] == cid) ||
          (node != null && xn == node) ||
          (known != null && xn == known)) {
        return x;
      }
    }
    return null;
  }

  bool _onlyViaLora() {
    final c = contact;
    return !isGroup &&
        _neighborHit() == null &&
        c != null &&
        c.loraAt > 0 &&
        js.now() - c.loraAt < 30 * 60000;
  }

  bool _loraBlocksAttachments() {
    if (!_onlyViaLora()) return false;
    toast(t('loraNoAttachments'));
    return true;
  }

  String? _safeNode(String cid) {
    try {
      return api.nodeOf(cid);
    } catch (_) {
      return null;
    }
  }

  String? get banner {
    final c = contact;
    if (isGroup || c == null) return null;
    if (c.conflict) return 'red';
    return c.identityVerified ? null : 'amber';
  }

  Object? _dialAttempt;
  bool _startingCall = false;

  Future<void> call({bool video = false}) async {
    if (_dialAttempt != null || _startingCall) return;
    final peer = id;
    final core = _callCore;
    final attempt = Object();
    try {
      if (canShowCallRoutes && (_neighborHit() == null || st.settings.relayOnly)) {
        var access = core.callAccess(peer);
        if (access != null && !access.ready &&
            (access.recover != null || access.simplex == SimplexCallStatus.unpaired ||
             access.simplex == SimplexCallStatus.connecting ||
             access.simplex == SimplexCallStatus.validating)) {
          final identity = contact?.ik;
          final profile = st.settings.profile;
          bool current() => mounted && identical(_dialAttempt, attempt) &&
              _onTop && widget.lock?.locked != true && !st.lockedCall &&
              WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
              id == peer && identical(core, _callCore) && st.call == null &&
              st.settings.profile == profile && contact?.ik == identity &&
              contact?.conflict == false && tool == null;
          focus.unfocus();
          setState(() {
            _dialVideo = video;
            _dialAttempt = attempt;
          });
          final ready = await core.awaitCallRoute(peer, access, current);
          if (!current()) return;
          access = ready ? core.callAccess(peer) : null;
        }
        if (access?.ready != true) {
          toast(t(access?.simplex == SimplexCallStatus.disabled
              ? 'rtcOff' : 'call_unreachable'));
          return;
        }
      }
      _startingCall = true;
      if (video) {
        await _callCore.startVideoCall(peer);
      } else {
        await _callCore.startCall(peer);
      }
    } catch (e) {
      if (!mounted || id != peer) return;
      final code = e is RipploError ? e.code : 'call_unsupported';
      toast(t('err_$code'));
    } finally {
      if (_dialAttempt == null || identical(_dialAttempt, attempt)) {
        _startingCall = false;
      }
      if (mounted && identical(_dialAttempt, attempt)) {
        setState(() => _dialAttempt = null);
      }
    }
  }

  String authorOf(Msg m) => m.from == 'me'
      ? t('you')
      : isGroup
      ? groupMemberName(st, chat!, m.from)
      : (st.contact(m.from)?.name ?? '').ifEmpty('Messenger');

  String whoName(Object? who) {
    if (who == st.profile?.ripploId) return t('you');
    return (st.contact('$who')?.name ?? '').ifEmpty('Messenger');
  }

  String kindLabel(Object? kind) => t(
    kind == 'file'
        ? 'documentLabel'
        : kind == 'video'
        ? 'videoMessage'
        : kind == 'voice'
        ? 'voiceMessage'
        : 'photoMessage',
  );

  String snippet(Msg m) => (m.text ?? '').ifEmpty(kindLabel(m.att?.kind));

  String _names(Iterable<Object?> ids) => ids.map((x) => whoName(x)).join(', ');

  String? groupLabel(Msg m) {
    if (!isGroup || m.from != 'me') return null;
    final un = m.undelivered ?? const <Object?>[];
    final me = st.profile?.ripploId;
    final done = (chat?.members ?? const <Object?>[])
        .where((x) => x != me && !un.contains(x))
        .toList();
    if (done.isEmpty) return null;
    final routes = m['groupRoutes'];
    final names = t('deliveredTo', {'names': _names(done)});
    final paths = <String>{};
    if (routes is Map) {
      for (final id in done) {
        final info = routes[id];
        if (info is! Map) continue;
        final name =
            _receiptLabel(info['relayReceipt']) ?? routeName(info['route']);
        if (name != null) paths.add(info['tor'] == true ? '$name · Tor' : name);
      }
    }
    final ok = paths.isEmpty ? names : '$names · ${paths.join(' / ')}';
    return un.isEmpty ? ok : '$ok · ${t('notReached', {'names': _names(un)})}';
  }

  String? _receiptLabel(Object? provider) =>
      provider == 'EMQX' || provider == 'HiveMQ'
      ? t('relayReceipt', {'provider': provider})
      : null;

  String? _confirmedRoute(Msg m) {
    final receipt = _receiptLabel(m['relayReceipt']);
    if (receipt != null) return receipt;
    final path = routeName(m['deliveryRoute']);
    return path != null && m['deliveredViaTor'] == true ? '$path · Tor' : path;
  }

  String statusLabel(Msg m) {
    if (m.waiting && m.attachmentMissing) return t('mediaMissing');
    if (m.waiting && m['torRequired'] == true) {
      if (!st.settings.maximum) return t('torResumeProfile');
      if (widget.live && !_callCore.mobile.torReady) return t('torPending');
    }
    if (m.awaitingRelay) {
      if (m.privateSubmitted) {
        return t('privateSubmission', {
          'path': routeName(m['privateSubmission'])!,
        });
      }
      if (!m.relaySubmitted && widget.live && _callCore.mobile.enabled &&
          !_callCore.mobile.torReady) {
        return t('torPending');
      }
      return t(m.relaySubmitted ? 'mobileSubmitted' : 'mobilePending');
    }
    final g = groupLabel(m);
    if (g != null && (m.status == 'delivered' || m.status == 'out_of_range')) {
      return g;
    }
    if (m.status == 'delivered' && !isGroup) {
      if (m['readByPeer'] == true) return t('readByPeer');
      final receipt = _receiptLabel(m['relayReceipt']);
      if (receipt != null) return receipt;
      final path = _confirmedRoute(m);
      if (path != null) return t('routeDelivered', {'path': path});
      if (m['viaInternet'] == true) return t('netDelivered');
    }
    final hops = (m['hops'] as num?) ?? 0;
    return m.status == 'delivered' && hops > 1
        ? t('viaPhones', {'n': hops - 1})
        : t('status_${m.status}');
  }

  Widget _deliveryPanel(Msg m) {
    final c = context.rc;
    final delivered =
        m.status == 'delivered' && !m.awaitingRelay && !m.externalCopy;
    final route = delivered && !isGroup ? _confirmedRoute(m) : null;
    final detail = route != null && m['readByPeer'] == true
        ? '${statusLabel(m)} · $route'
        : statusLabel(m);
    final icon = switch (route == null ? null : m['deliveryRoute']) {
      'bluetooth' => LucideIcons.bluetooth,
      'p2p' => LucideIcons.users,
      'localWifi' || 'wifi' || 'p2pWifi' => LucideIcons.wifi,
      'mqttRelay' ||
      'p2pMobile' ||
      'meshtastic' ||
      'radio' => LucideIcons.radioTower,
      _ => delivered ? LucideIcons.checkCheck : LucideIcons.historyClock,
    };
    Widget capsule(
      String text,
      LucideData glyph,
      Color tone, {
      bool pressed = false,
    }) {
      return AnimatedContainer(
        duration: motion(context, kMotion),
        curve: kMotionCurve,
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(17),
          border: Border.all(
            color: tone.withValues(alpha: pressed ? .55 : .24),
          ),
          gradient: LinearGradient(
            colors: [
              Color.alphaBlend(
                tone.withValues(alpha: pressed ? .22 : .1),
                c.surface2,
              ),
              c.surface2,
            ],
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Lucide(glyph, color: tone, size: 15),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                text,
                style: _s(context, 12, tone, w: FontWeight.w600),
              ),
            ),
          ],
        ),
      );
    }

    return TweenAnimationBuilder<double>(
      key: ValueKey('delivery-panel-${m.id}'),
      tween: Tween(begin: 0, end: 1),
      duration: motion(context, kMotion),
      curve: Curves.easeOutCubic,
      builder: (_, v, child) => Opacity(
        opacity: v,
        child: Transform.translate(
          offset: Offset(0, -6 * (1 - v)),
          child: child,
        ),
      ),
      child: Wrap(
        alignment: WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 6,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: capsule(detail, icon, c.actionText),
          ),
          if (!m.awaitingRelay && !m.externalCopy && !m.unsent)
            Pressable(
              label: t('unsend'),
              radius: kRadiusPill,
              onTap: () => confirmUnsend(m),
              builder: (_, pressed) => ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Center(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: capsule(
                    t('unsend'),
                    LucideIcons.reply,
                    c.danger,
                    pressed: pressed,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  void confirmUnsend(Msg m) {
    if (m.externalCopy) return;
    ui.confirm = ConfirmRequest(
      title: t('unsendTitle'),
      text: t('unsendText'),
      ok: t('unsend'),
      danger: true,
      onOk: () async {
        try {
          await api.unsendMessage(id, m.id);
        } catch (e) {
          fail(e);
        }
      },
    );
  }

  void sure() {
    ui.confirm = ConfirmRequest(
      title: t('imSure'),
      text: t('imSureConfirm'),
      ok: t('confirm'),
      onOk: () => api.markVerified(id),
    );
  }

  Future<void> retryMesh() async {
    final peer = id;
    final ok = await api.verifyNearby(peer);
    if (!mounted || peer != id) return;
    toast(
      contact?.conflict == true
          ? t('conflictWarning')
          : ok
          ? t('verifiedOk')
          : t('verifyFailed'),
    );
  }

  void onText(String v) {
    if (widget.live && v.trim().isNotEmpty) fire(api.sendTyping(id));
  }

  Future<void> _buzz() async {
    if (!widget.live || !canCall) return;
    final recipient = id;
    try {
      await api.core.sendBuzz(recipient);
    } catch (error) {
      if (mounted && recipient == id) {
        fail(error);
      }
    }
  }

  Future<void> send() async {
    final v = text.text.trim();
    if ((v.isEmpty && staged.isEmpty) || v.length > api.maxText) return;
    if (staged.isNotEmpty && _loraBlocksAttachments()) return;
    final items = staged;
    final album =
        items.length > 1 &&
            items.every((e) => e.kind == 'image' || e.kind == 'video')
        ? newAlbum()
        : null;
    var queued = 0;
    final recipient = id;
    final reply = replyTo;
    final to = reply?.id;
    setState(() {
      choosingAttachment = false;
      staged = [];
      replyTo = null;
      text.clear();
    });
    try {
      if (items.isEmpty) {
        await api.sendText(id, v, to);
        return;
      }
      if (widget.live) fire(api.core.sendActivity(recipient, 'file'));
      for (var i = 0; i < items.length; i++) {
        final last = i == items.length - 1;
        final bytes = await items[i].read();
        final type = items[i].type;
        await api.sendAttachment(
          recipient,
          (bytes: bytes, type: type, duration: null),
          items[i].kind,
          name: items[i].name,
          album: album == null ? null : '$album:$i',
          caption: last && v.isNotEmpty ? v : null,
          replyTo: i == 0 ? to : null,
        );
        items[i].release();
        queued++;
      }
    } catch (e) {
      if (!mounted || recipient != id) {
        for (final item in items.skip(queued)) {
          item.release();
        }
        return;
      }
      setState(() {
        if (queued == 0 &&
            text.text.isEmpty &&
            staged.isEmpty &&
            reply != null &&
            !reply.unsent) {
          replyTo ??= reply;
        }
        if (queued < items.length) staged = [...items.skip(queued), ...staged];
        if (text.text.isEmpty && v.isNotEmpty) text.text = v;
      });
      if (e is RipploError) {
        fail(e);
      } else {
        toast(t('saveFailed'));
      }
    }
  }

  Future<void> sendPoint(ChatPoint point) async {
    final reply = replyTo;
    setState(() {
      tool = null;
      choosingAttachment = false;
      replyTo = null;
    });
    try {
      await api.core.sendLocation(id, point.message, point.accuracy, reply?.id);
    } catch (e) {
      if (!mounted) return;
      setState(() => replyTo ??= reply);
      fail(e);
    }
  }

  String? tiny;
  bool tinyBusy = false;
  Future<void> pickTiny() async {
    if (mediaLocked) {
      toast(t('err_media_locked'));
      return;
    }
    final recipient = id;
    try {
      final file = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 512,
        maxHeight: 512,
        requestFullMetadata: false,
      );
      if (file == null || !mounted || recipient != id) return;
      if (await file.length() > api.maxFile) {
        toast(t('fileTooBig'));
        return;
      }
      final encoded = await compute(
        encodeMeshThumbnail,
        await file.readAsBytes(),
      );
      if (mounted && recipient == id) setState(() => tiny = encoded);
    } catch (_) {
      if (mounted) toast(t('tinyFailed'));
    }
  }

  Future<void> sendTiny() async {
    if (tinyBusy || tiny == null || isGroup || mediaLocked) return;
    setState(() => tinyBusy = true);
    try {
      await api.sendText(id, tiny!);
      if (mounted) setState(() => tiny = null);
    } catch (e) {
      if (mounted) fail(e);
    } finally {
      if (mounted) setState(() => tinyBusy = false);
    }
  }

  // Only fold rows from this history window. Selection, replies, individual
  // actions and legacy saves still address the underlying X1 messages.
  final _xfHosts = <String, String>{};
  final _xfCards = <String, List<Msg>>{};
  final _xfExpanded = <String>{};
  final _xfSnapshots = <String, Future<XftpSeriesStatus>>{};

  void _groupXftp(Iterable<Msg> rows) {
    _xfHosts.clear();
    _xfCards.clear();
    if (!widget.live || isGroup || _selected.isNotEmpty) return;
    final groups = <(String, String, String, int, int), List<Msg>>{};
    for (final m in rows) {
      final part = XftpPart.fromRow(m);
      if (part == null || m.chatId != id || _reactions.containsKey(m.id)) {
        continue;
      }
      (groups[(m.from, part.group, part.name, part.total, part.unit)] ??= []).add(m);
    }
    for (final group in groups.values) {
      final host = group.last.id;
      _xfCards[host] = group;
      for (final item in group) {
        _xfHosts[item.id] = host;
      }
    }
    _xfExpanded.retainAll(_xfCards.keys.toSet());
    _xfSnapshots.removeWhere((key, _) => !_xfCards.containsKey(key));
  }

  String _xfError(Object error) {
    if (error is PlatformException && error.code == 'no_space') return t('xftpSpace');
    if (error is SxException && const {
      'xftpWrongSource', 'xftpIncomplete', 'xftpStillPending',
    }.contains(error.code)) {
      return t(error.code);
    }
    return t('xftpError');
  }

  Widget _xfCard(Msg anchor, List<Msg> rows, Color fg) {
    final part = XftpPart.fromRow(anchor)!;
    final outgoing = anchor.from == 'me';
    final expanded = _xfExpanded.contains(anchor.id);
    // Hydrate off-page summaries once. Overlay live state below on every
    // rebuild so progress never waits for a database read.
    final snapshot = rows.length == part.count ? null :
        _xfSnapshots.putIfAbsent(anchor.id, () => api.core.xftp.seriesStatus(anchor, part));
    return FutureBuilder<XftpSeriesStatus>(
      key: ValueKey('xftp-${anchor.id}'),
      future: snapshot,
      builder: (context, data) {
        final status = data.data?.copy() ?? XftpSeriesStatus(part, outgoing);
        final loaded = st.msgs(id) ?? rows;
        Msg? unknown;
        for (final item in loaded) {
          final info = item['xfPart'];
          if (info is! Map || info['group'] != part.group || item.from != anchor.from) {
            continue;
          }
          final rate = api.core.xftp.progress(item);
          status.add(item, id, percent: rate?.percent ?? 0, speed: rate?.speed ?? 0);
          if (item.status == 'xftpUnknown') unknown = item;
        }
        final pending = unknown;
        final ready = status.complete == part.count;
        final sending = outgoing ? api.core.xftp.sending(part) : null;
        final held = outgoing && sending == null && api.core.xftp.pausedSource(id, part);
        final paused = held || (sending ?? _xfQueue)?.paused == true;
        final eta = paused ? null : status.remainingSeconds;
        final resume = status.resumable && !_preparingXftp && sending == null &&
            data.connectionState != ConnectionState.waiting;
        final missing = status.known < part.count;
        final action = status.broken ? 'xftpIncomplete'
            : resume && held ? 'xftpResume'
            : resume ? 'xftpReselect'
            : outgoing && missing && !_preparingXftp && !status.resumable ? 'xftpIncomplete'
            : outgoing && status.unknown ? 'status_xftpUnknown'
            : outgoing && !ready ? 'status_xftpSending'
            : ready ? 'documentSave'
            : missing ? 'xftpWaitingParts' : 'xftpDownloadAll';
        void tap() {
          if (resume && held) {
            if (!api.core.xftp.resumePaused(anchor)) toast(t('xftpError'));
          } else if (resume) {
            fire(_pickXftp(resume: anchor));
          } else if (outgoing && pending != null) {
            fire(_openXftp(pending));
          } else if (ready || (!outgoing && !missing)) {
            fire(_openXftp(anchor, combine: part, download: !ready));
          }
        }
        final disabled = status.broken || _preparingXftp || sending != null ||
            (!ready && !resume && pending == null && (outgoing || missing));
        final label = Att(st.map({
          'kind': 'file', 'name': part.name, 'size': part.total,
        }));
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DocumentBubble(label, fg, disabled ? null : tap, actionLabel: t(action)),
            SizedBox(
              width: 230, height: 4,
              child: ColoredBox(
                color: fg.withValues(alpha: .14),
                child: FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: status.percent / 100,
                  child: ColoredBox(color: fg),
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text('XFTP · ${status.percent}% · ${status.complete}/${part.count}',
                style: _s(context, 12, fg)),
            if (eta != null)
              Text(t('streamEta', {'time': transferTime(eta)}),
                  style: _s(context, 12, fg)),
            if (resume && held)
              SizedBox(width: 230, child: Row(children: [
                Expanded(child: Text(t('xftpPaused'), style: _s(context, 12, fg))),
                RIconBtn(icon: LucideIcons.play, label: t('xftpResume'), onTap: tap),
                RIconBtn(icon: LucideIcons.x, label: t('xftpStop'),
                    onTap: () => fire(api.core.xftp.stopPaused(anchor))),
              ])),
            if (sending != null && !identical(sending, _xfQueue))
              SizedBox(width: 230, child: _xftpProgress(sending)),
            if (outgoing && ready)
              Text(t(status.allDelivered ? 'status_delivered' : 'status_xftpSent'),
                  style: _s(context, 12, fg)),
            if (!expanded)
              if (rows.length == part.count)
                _meta(context, anchor, fg, album: rows)
              else
                Text(timeLabel(anchor.ts), style: _s(context, 11, fg)),
            RBtn(
              kind: RBtnKind.ghost,
              text: t(expanded ? 'xftpHideParts' : 'xftpShowParts'),
              onTap: () => setState(() {
                if (expanded) {
                  _xfExpanded.remove(anchor.id);
                } else {
                  _xfExpanded.add(anchor.id);
                }
              }),
            ),
          ],
        );
      },
    );
  }

  bool _preparingXftp = false;
  bool _retainXftp = true;
  XftpQueue? _xfQueue;
  Msg? _xfResumeAnchor;
  final _xfPending = <({String peer, String token, String name, int size})>[];

  void _cancelXftp() {
    _xfResumeAnchor = null;
    for (final item in _xfPending) {
      fire(api.core.documents.discard(item.token));
    }
    _xfPending.clear();
  }

  Widget _xftpProgress([XftpQueue? automatic]) {
    final queue = automatic ?? _xfQueue;
    if (queue == null || queue.total < 2) return Text(t('xftpPreparing'));
    return Row(children: [
      Expanded(child: Text(
        'XFTP ${queue.started}/${queue.total} · '
        '${t(queue.paused ? 'xftpPaused' : queue.verifying ? 'xftpVerifying' : 'xftpQueue')}',
      )),
      if (!queue.stopped && (queue.started < queue.total || queue.onPause != null || queue.paused)) ...[
        RIconBtn(
          icon: queue.paused ? LucideIcons.play : LucideIcons.pause,
          label: t(queue.paused ? 'xftpResume' : 'xftpPause'),
          onTap: () => setState(() => queue.paused = !queue.paused),
        ),
        RIconBtn(
          icon: LucideIcons.x,
          label: t('xftpStop'),
          onTap: () => setState(queue.cancel),
        ),
      ],
    ]);
  }

  Future<void> _sendXftp() async {
    if (_xfPending.isEmpty ||
        _preparingXftp ||
        _xfPending.first.peer != id ||
        mediaLocked ||
        widget.lock?.locked == true ||
        st.call != null) {
      return;
    }
    final batch = _xfPending.toList();
    final resume = _xfResumeAnchor;
    _xfPending.clear();
    final core = api.core;
    showTool(null);
    setState(() => _preparingXftp = true);
    bool canContinue(String peer) =>
        mounted && id == peer && identical(api.core, core) &&
        !mediaLocked && widget.lock?.locked != true && st.call == null;
    final peer = batch.first.peer;
    final counts = {
      for (final pick in batch) pick.token: core.xftp.partCount(peer, pick.size, resume: resume),
    };
    final queue = XftpQueue(
      counts.values.fold<int>(0, (n, count) => n + count),
      () => canContinue(peer),
      () => setState(() {}),
    );
    _xfQueue = queue;
    try {
      while (batch.isNotEmpty && queue.active) {
        final pick = batch.first;
        // Only wait on unsubmitted items. The SDK may already own the
        // previous item even when its native acknowledgement timed out.
        for (final ms in const [500, 1000, 2000, 4000, 8000]) {
          if (!queue.active || core.xftp.available(pick.peer)) break;
          await Future<void>.delayed(Duration(milliseconds: ms));
        }
        if (!queue.active) break;
        if (!core.xftp.available(pick.peer)) {
          if (mounted) toast(t('xftpError'));
          break;
        }
        batch.removeAt(0);
        await core.xftp.send(pick.peer, pick.name, pick.size, pick.token,
            queue: queue, resume: resume, retain: _retainXftp, counted: counts[pick.token]);
      }
    } catch (error) {
      if (!queue.stopped && mounted && widget.live && !mediaLocked) {
        toast(_xfError(error));
      }
    } finally {
      _xfQueue = null;
      if (batch.isNotEmpty && queue.active &&
          tool == null && _xfPending.isEmpty) {
        _xfResumeAnchor = resume;
        _xfPending.addAll(batch);
        batch.clear();
        showTool('xftpConfirm');
      }
      for (final item in batch) {
        fire(core.documents.discard(item.token));
      }
      if (mounted) setState(() => _preparingXftp = false);
    }
  }

  Future<void> _pickXftp({Msg? resume}) async {
    if (_preparingXftp ||
        mediaLocked ||
        isGroup ||
        !api.core.xftp.available(id)) {
      if (resume != null) toast(t('xftpError'));
      return;
    }
    final recipient = id;
    final docs = api.core.documents;
    final tokens = <String>[];
    setState(() => _preparingXftp = true);
    try {
      final result = await ChatDocuments.channel
          .invokeMapMethod<String, Object?>('pick', {
            'large': true,
            'stream': true,
            'xftp': true,
            'limit': resume == null ? _maxStaged - staged.length : 1,
          });
      if (result == null) return;
      final rows = (result['items'] as List? ?? [result])
          .whereType<Map>()
          .toList();
      for (final row in rows) {
        if (row['token'] case final String token) tokens.add(token);
      }
      if (!mounted ||
          recipient != id ||
          mediaLocked ||
          widget.lock?.locked == true ||
          rows.isEmpty) {
        return;
      }
      if (rows.length != tokens.length ||
          rows.any(
            (row) =>
                row['size'] is! int ||
                row['size'] <= 0 ||
                row['size'] > XftpPart.maxSize,
          )) {
        toast(t('xftpLimit'));
        return;
      }
      if (resume != null) {
        final part = XftpPart.fromRow(resume);
        if (part == null || rows.length != 1 || resume.chatId != id ||
            part.total != rows.single['size'] ||
            part.name != documentName(rows.single['name'])) {
          toast(t('xftpWrongSource'));
          return;
        }
      }
      _xfResumeAnchor = resume;
      _xfPending.addAll([
        for (final row in rows)
          (
            peer: recipient,
            token: row['token'] as String,
            name: documentName(row['name']),
            size: row['size'] as int,
          ),
      ]);
      tokens.clear();
      showTool('xftpConfirm');
    } catch (e) {
      if (mounted) {
        toast(
          t(
            e is PlatformException && e.code == 'limit'
                ? 'fileLimit'
                : 'xftpError',
          ),
        );
      }
    } finally {
      for (final token in tokens) {
        fire(docs.discard(token));
      }
      if (mounted) setState(() => _preparingXftp = false);
    }
  }

  void _draftFileRequest(Msg m) {
    if (!widget.live || mediaLocked || m.unsent || id != m.chatId ||
        m.from != id || widget.lock?.locked == true) {
      return;
    }
    if (text.text.isNotEmpty || staged.isNotEmpty || replyTo != null) {
      toast(t('xftpDraftBusy'));
      return;
    }
    // A reply binds the request to this file without copying an untrusted
    // filename into the message. Sending still requires the user's action.
    replyToMessage(m);
    text.text = t('xftpRequestText');
    focus.requestFocus();
  }

  Future<void> _openXftp(Msg m, {XftpPart? combine, bool download = false}) async {
    if (exporting || mediaLocked || !widget.live || m.unsent ||
        (download && _preparingXftp)) {
      return;
    }
    final core = api.core;
    XftpQueue? queue;
    exporting = true;
    try {
      if (m.from != 'me' &&
          (combine != null || m['xfSaved'] == true || m['localFile'] != null)) {
        if (!await ChatDocuments.allowStreamName(
              context,
              combine?.name ?? (m.att?['name'] as String? ?? ''),
            ) ||
            !mounted ||
            !widget.live ||
            mediaLocked ||
            m.unsent ||
            id != m.chatId) {
          return;
        }
      }
      if (combine != null) {
        bool current() => mounted && widget.live && identical(api.core, core) &&
            id == m.chatId && !mediaLocked && !m.unsent && widget.lock?.locked != true;
        if (!current()) return;
        if (download) {
          if (_preparingXftp || st.call != null) return;
          queue = XftpQueue(combine.count, () => current() && st.call == null,
              () => setState(() {}));
          _xfQueue = queue;
          setState(() => _preparingXftp = true);
        }
        final saved = queue == null
            ? await core.xftp.saveParts(m, current)
            : await core.xftp.downloadAndSave(m, queue);
        if (mounted && widget.live && !mediaLocked) {
          if (saved == null) toast(t('xftpNeedParts'));
          if (saved == true) toast(t('documentSaved'));
        }
        return;
      }
      final saved = await api.core.xftp.open(m);
      if (saved && mounted) toast(t('documentSaved'));
    } catch (error) {
      if (mounted && widget.live && !mediaLocked && queue?.stopped != true) {
        toast(_xfError(error));
      }
    } finally {
      if (queue != null) {
        _xfQueue = null;
        _xfSnapshots.remove(m.id);
        if (mounted) setState(() => _preparingXftp = false);
      }
      exporting = false;
    }
  }

  Future<void> pickDocument() async {
    if (mediaLocked) {
      toast(t('err_media_locked'));
      return;
    }
    final recipient = id;
    final docs = api.core.documents;
    final stream = !isGroup && docs.preferInternet(recipient);
    if ((!stream && _loraBlocksAttachments()) || staged.length >= _maxStaged) {
      return;
    }
    if (docs.busy) {
      toast(t('streamBusy'));
      return;
    }
    try {
      final raw = await ChatDocuments.channel.invokeMapMethod<String, Object?>(
        'pick',
        {
          'large': !isGroup,
          'stream': stream,
          'limit': _maxStaged - staged.length,
        },
      );
      if (raw == null) return;
      final rows = raw['items'] as List? ?? [raw];
      final batch = Object();
      final pending = <StagedMedia>[];
      String? issue;
      for (final row in rows.whereType<Map>()) {
        final token = row['token'],
            inline = row['inline'],
            size = row['size'],
            bytes = row['bytes'];
        final name = documentName(row['name']);
        final active =
            mounted &&
            id == recipient &&
            !mediaLocked &&
            widget.lock?.locked != true;
        if (token is String) {
          if (active &&
              !isGroup &&
              size is int &&
              docs.stage(recipient, name, size, token, fileBatch: batch)) {
            continue;
          }
          fire(docs.discard(token));
          issue = size is int && size > 2000000000
              ? 'streamWifi'
              : 'streamRoute';
        } else if (inline is String || bytes is Uint8List) {
          final item = StagedMedia(
            inlineToken: inline as String?,
            fileSize: size is int && size >= 0 ? size : null,
            bytes: bytes as Uint8List?,
            kind: 'file',
            type: 'application/octet-stream',
            name: name,
          );
          if (!active || staged.length + pending.length >= _maxStaged) {
            item.release();
            issue = 'fileLimit';
            continue;
          }
          pending.add(item);
        } else {
          issue = row['error'] == 'fileTooBig' ? 'fileTooBig' : 'documentError';
        }
      }
      if (pending.isNotEmpty) stageMedia(pending);
      if (issue != null && mounted && recipient == id) toast(t(issue));
    } catch (e) {
      if (mounted) {
        toast(
          t(
            e is PlatformException && e.code == 'limit'
                ? 'fileLimit'
                : e is PlatformException && e.code == 'too_big'
                ? 'fileTooBig'
                : 'documentError',
          ),
        );
      }
    }
  }

  bool exporting = false;
  Future<void> saveDocument(Att att) async {
    if (exporting) return;
    exporting = true;
    try {
      final saved = await ChatDocuments.save(context, att);
      if (saved && mounted) toast(t('documentSaved'));
    } catch (_) {
      if (mounted) toast(t('saveFailed'));
    } finally {
      exporting = false;
    }
  }

  Future<void> pickFiles({
    bool videos = false,
    bool camera = false,
    List<({int id, bool video})>? recent,
  }) async {
    _closePanel();
    if (camera) focus.unfocus();
    if (staged.length >= _maxStaged) {
      toast(t('galleryOne'));
      return;
    }
    if (mediaLocked) {
      toast(t('err_media_locked'));
      return;
    }
    final recipient = id;
    final docs = api.core.documents;
    final direct = !isGroup;
    if (!(direct && docs.preferInternet(recipient)) &&
        _loraBlocksAttachments()) {
      return;
    }
    try {
      await ChatDocuments.pickGallery(
        documents: docs,
        peer: recipient,
        slots: _maxStaged - staged.length,
        videos: videos,
        camera: camera,
        recent: recent,
        direct: direct,
        stillHere: () =>
            mounted &&
            id == recipient &&
            !mediaLocked &&
            widget.lock?.locked != true,
        onInline: (path, mime) {
          if (staged.length >= _maxStaged) {
            fire(deleteMedia(path));
            return;
          }
          stageMedia([
            StagedMedia(
              path: path,
              galleryCache: true,
              kind: mime.startsWith('video/') ? 'video' : 'image',
              type: mime,
            ),
          ]);
        },
        onError: (key) => toast(t(key)),
      );
    } catch (e) {
      if (mounted && id == recipient) {
        toast(
          t(
            e is PlatformException && e.code == 'busy'
                ? 'streamBusy'
                : camera
                ? 'cameraUnavailable'
                : 'documentError',
          ),
        );
      }
    }
  }

  void onDown(PointerDownEvent e, Msg m) {
    if (e.kind == PointerDeviceKind.mouse && e.buttons != kPrimaryButton) {
      return;
    }
    _swipeReset?.cancel();
    swiped = false;
    drag = SwipeDrag(m, e.position.dx, e.position.dy);
  }

  // Compete in Flutter's gesture arena with the quote, link and media taps.
  // A raw pointer timer would open the menu but leave the child's tap active.
  void _longPressMessage(Msg m) {
    if (drag?.locked == true || rec || _selected.isNotEmpty) return;
    drag = null;
    HapticFeedback.mediumImpact();
    _showActions(m);
  }

  void onMove(PointerMoveEvent e) {
    final d = drag;
    if (d == null) return;
    final dx = e.position.dx - d.x;
    final dy = e.position.dy - d.y;
    if (!d.locked) {
      if (dy.abs() > 12 && dy.abs() > dx.abs()) {
        drag = null;
        return;
      }
      if (dx.abs() < 12) return;
      d.locked = true;
    }
    setState(() {
      offsetId = d.m.id;
      offsetX = dx.clamp(-72, 72).toDouble();
      offsetRest = false;
    });
  }

  void endDrag(bool commit) {
    final d = drag;
    if (d == null) return;
    final hit = d.locked && commit && offsetX.abs() >= _swipe;
    if (d.locked) {
      swiped = true;
      _swipeReset = Timer(
        const Duration(milliseconds: 80),
        () => swiped = false,
      );
    }
    if (hit) {
      HapticFeedback.lightImpact();
    }
    setState(() {
      if (hit) replyTo = d.m;
      offsetId = d.m.id;
      offsetX = 0;
      offsetRest = true;
    });
    drag = null;
  }

  void toggleStatus(Msg m) {
    if (!swiped) setState(() => shown = shown == m.id ? null : m.id);
  }

  void _viewedMedia(Msg item) {
    if (!widget.live || item.from != id || item['askRead'] != true) return;
    final active = viewer;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_readContext ||
          !_historyReady ||
          active == null ||
          viewer != active ||
          item.unsent ||
          item.attachmentMissing ||
          ModalRoute.isCurrentOf(context) == false) {
        return;
      }
      api.markRead(id, visibleIds: {item.id}, clearUnread: false);
    });
  }

  void openMedia(Msg m, {List<Msg>? album}) {
    if (swiped || m.unsent || viewer != null) return;
    focus.unfocus();
    if (m.att?.kind != 'image' || album != null) fire(stopAudio());
    setState(() {
      viewer = m;
      _viewingAlbum = album;
    });
    _viewedMedia(m);
  }

  void jump(Object? mid) {
    final series = _xfHosts[mid];
    if (series != null && mid != series && !_xfExpanded.contains(series)) {
      setState(() => _xfExpanded.add(series));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) jump(mid);
      });
      return;
    }
    final host = _albumHosts[mid];
    if (host != null && !_expandedAlbums.contains(host)) {
      setState(() => _expandedAlbums.add(host));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) jump(mid);
      });
      return;
    }
    final cx = keys['$mid']?.currentContext;
    if (cx == null) {
      if (_window != null &&
          mid is String &&
          !_window!.ids.contains(mid) &&
          _cursor!.contains(mid)) {
        fire(_open(around: mid));
        return;
      }
      final visible = msgs.where((m) => !_isReaction(m)).toList();
      final index = visible.indexWhere((m) => m.id == mid);
      if (index >= 0 && index < visible.length - historyLimit) {
        setState(() => historyLimit = visible.length - index);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) jump(mid);
        });
      }
      return;
    }
    Scrollable.ensureVisible(
      cx,
      alignment: .5,
      duration: motion(context, const Duration(milliseconds: 300)),
      curve: Curves.ease,
    );
    setState(() {
      flashId = host ?? '$mid';
      flashSeq++;
    });
    final seq = flashSeq;
    _flashTimer?.cancel();
    _flashTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted && flashSeq == seq) setState(() => flashId = null);
    });
  }

  Future<void> stopAudio() async {
    _audioRevision++;
    final a = audio;
    final f = audioFile;
    audio = null;
    audioFile = null;
    if (mounted && _voice != null) setState(() => _voice = null);
    try {
      await a?.dispose();
    } catch (_) {}
    await deleteMedia(f);
  }

  Future<void> play(Msg m) async {
    final was = playing;
    final stopped = stopAudio();
    final att = m.att;
    if (was == m.id || att == null || m.unsent || !mounted) return stopped;
    final revision = _audioRevision;
    final epoch = playbackEpoch.value;
    bool current() =>
        mounted &&
        revision == _audioRevision &&
        !m.unsent &&
        epoch == playbackEpoch.value &&
        widget.lock?.locked != true;
    setState(() => _voice = m);
    try {
      await stopped;
      if (!current()) return;
      final bytes = await api.core.readMedia(att);
      if (!current()) return;
      if (bytes == null) throw const FormatException();
      final path = await writeMedia(bytes, att.mime, epoch: epoch);
      if (!current()) {
        await deleteMedia(path);
        return;
      }
      audioFile = path;
      final p = AudioPlayer();
      audio = p;
      await p.setFilePath(path);
      if (!current()) return;
      p.processingStateStream.listen((s) {
        if (s == ProcessingState.completed && identical(audio, p)) {
          fire(stopAudio());
        }
      });
      if (current()) await p.play();
    } catch (_) {
      if (!current()) return;
      toast(t('playFailed'));
      await stopAudio();
    }
  }

  Timer? _holdTimer;
  int? _voicePointer;
  Offset _voiceOrigin = Offset.zero;
  bool _startingVoice = false;
  bool _holding = false;
  bool _abortVoice = false;

  bool _finishingVoice = false;

  void _interruptVoice() {
    if (!mounted) return;
    if (_voice != null) fire(stopAudio());
    _holdTimer?.cancel();
    _holding = false;
    _voicePointer = null;
    final interrupted = recorder != null || (_startingVoice && !_abortVoice);
    _abortVoice = true;
    if (recorder != null) fire(stopRec(true));
    if (interrupted) toast(t('voiceInterrupted'));
  }

  void _voiceDown(PointerDownEvent event) {
    if (_voicePointer != null || _startingVoice || _finishingVoice || rec) {
      return;
    }
    _voicePointer = event.pointer;
    _voiceOrigin = event.position;
    _holdTimer = Timer(const Duration(milliseconds: 320), () {
      _holding = true;
      fire(startRec());
    });
  }

  void _voiceMove(PointerMoveEvent event) {
    if (event.pointer != _voicePointer) return;
    final delta = event.position - _voiceOrigin;
    if (delta.dx < -65) {
      _voiceEnd(event, cancel: true);
    } else if (delta.dy < -60 && _holding) {
      _voicePointer = null;
      setState(() => _holding = false);
      HapticFeedback.selectionClick();
    }
  }

  void _voiceEnd(PointerEvent event, {bool cancel = false}) {
    if (event.pointer != _voicePointer) return;
    _holdTimer?.cancel();
    _voicePointer = null;
    if (!_holding) return;
    _holding = false;
    if (rec) {
      fire(stopRec(cancel));
    } else {
      _abortVoice = true;
    }
  }

  Future<void> startRec() async {
    if (_startingVoice ||
        _finishingVoice ||
        rec ||
        st.call != null ||
        st.lockedCall ||
        widget.lock?.locked == true ||
        !Notifications.foreground()) {
      return;
    }
    _closePanel();
    focus.unfocus();
    if (_loraBlocksAttachments()) return;
    _abortVoice = false;
    _startingVoice = true;
    try {
      await _startRecording();
    } finally {
      _startingVoice = false;
    }
  }

  Future<void> _startRecording() async {
    if (mediaLocked) {
      toast(t('err_media_locked'));
      return;
    }
    AudioRecorder? r;
    String? path;
    try {
      r = AudioRecorder();
      if (!await r.hasPermission()) {
        await r.dispose();
        toast(t('micDenied'));
        return;
      }
      if (!mounted || _abortVoice) {
        await r.dispose();
        return;
      }
      path = await newMediaPath('.m4a');
      if (!mounted || _abortVoice) {
        await r.dispose();
        await deleteMedia(path);
        return;
      }
      await r.start(
        const RecordConfig(encoder: AudioEncoder.aacLc),
        path: path,
      );
      if (!mounted || _abortVoice) {
        await r.cancel();
        await r.dispose();
        await deleteMedia(path);
        return;
      }
      samples.clear();
      startedAt = js.now();
      amp = r.onAmplitudeChanged(const Duration(milliseconds: 100)).listen((a) {
        if (!mounted || !identical(recorder, r)) return;
        final peak = a.current.isFinite
            ? math.pow(10, a.current / 20).toDouble().clamp(0.0, 1.0)
            : 0.0;
        samples.add(peak);
        if (!mounted) return;
        setState(() {
          liveBars = [...liveBars, 3 + (math.min(1, peak * 2.5) * 22).round()];
          if (liveBars.length > 32) {
            liveBars = liveBars.sublist(liveBars.length - 32);
          }
        });
      });
      recorder = r;
      if (widget.live) fire(api.core.sendActivity(id, 'voice'));
      recPath = path;
      tick = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() => recSec++);
      });
      setState(() {
        rec = true;
        recSec = 0;
        liveBars = [];
      });
    } catch (_) {
      try {
        await r?.dispose();
      } catch (_) {}
      await deleteMedia(path);
      if (mounted && !_abortVoice) toast(t('micDenied'));
    }
  }

  Future<void> stopRec(bool cancel) async {
    if (recorder == null || _finishingVoice) return;
    _finishingVoice = true;
    try {
      if (mounted) setState(() => rec = false);
      await _finishRecording(cancel);
    } finally {
      _finishingVoice = false;
    }
  }

  Future<void> _finishRecording(bool cancel) async {
    // Take ownership before the first await. Releasing a finger or disposing
    // the chat cannot send a recording that was just interrupted.
    final r = recorder!;
    final planned = recPath;
    final stream = amp;
    final seconds = math.max(1, ((js.now() - startedAt) / 1000).round());
    final recipient = id;
    recorder = null;
    recPath = null;
    amp = null;
    _holding = false;
    _voicePointer = null;
    tick?.cancel();
    String? out;
    try {
      await stream?.cancel();
    } catch (_) {}
    try {
      if (cancel) {
        await r.cancel();
      } else {
        out = await r.stop();
      }
    } catch (_) {
      if (!cancel && mounted) toast(t('micDenied'));
    } finally {
      try {
        await r.dispose();
      } catch (_) {}
      if (planned != out) await deleteMedia(planned);
    }
    if (out == null) return;
    Uint8List bytes;
    try {
      final file = File(out);
      if (await file.length() > api.maxFile) {
        if (mounted) toast(t('fileTooBig'));
        return;
      }
      bytes = await file.readAsBytes();
    } catch (_) {
      if (mounted) toast(t('micDenied'));
      return;
    } finally {
      await deleteMedia(out);
    }
    final s = summarizeSamples(samples);
    if (bytes.length < 800 || (s.peak != null && s.peak! < 0.02)) {
      toast(t('noSound'));
      return;
    }
    if (bytes.length > api.maxFile) {
      toast(t('fileTooBig'));
      return;
    }
    if (_loraBlocksAttachments()) return;
    try {
      await api.sendAttachment(
        recipient,
        (bytes: bytes, type: 'audio/mp4', duration: null),
        'voice',
        duration: seconds,
        wave: s.wave,
      );
    } catch (e) {
      fail(e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    _onTop = ModalRoute.isCurrentOf(context) != false;
    if (widget.live) _readAfterFrame(context);
    final identity = contact?.ik;
    final received = !isGroup && widget.live && _locationAllowed
        ? st.livePositions.get(id, identity, js.now())
        : null;
    final sharing = _liveSession;
    // Make space for the actions on short landscape screens. Return to the
    // normal composer (including any pending attachments) before sending.
    final shortPanel =
        choosingAttachment && MediaQuery.sizeOf(context).height < 500;
    // Build the message list and any open reaction sheet from one snapshot.
    final visible = _renderWindow(_visibleMessages());
    final media = MediaQuery.of(context);
    final viewport =
        media.size.height -
        media.padding.top -
        math.max(media.padding.bottom, media.viewInsets.bottom);
    // Keep the normal layout and avoid a second vertical scrollable when
    // there is room for both the composer and its pending actions.
    final compactPreviews =
        viewport < 500 ||
        media.textScaler.scale(16) > 24 ||
        (replyTo != null && staged.isNotEmpty) ||
        _preparingXftp;
    final previews = <Widget>[
      if (widget.live && Platform.isAndroid && !isGroup)
        DirectFileBar(
          api.core.documents,
          id,
          canReportRead: () => mounted && _historyReady && _canRead,
          canAutoReceive: () =>
              mounted &&
              _historyReady &&
              _canRead &&
              !mediaLocked &&
              contact?.identityVerified == true,
        ),
      if (_preparingXftp)
        Padding(
          padding: const EdgeInsets.all(8),
          child: _xftpProgress(),
        ),
      if (!shortPanel && replyTo != null) _replyBar(context, c),
      if (!shortPanel && staged.isNotEmpty) _stagedRow(context, c),
    ];
    final page = RPage(
      full: true,
      children: [
        if (_selected.isEmpty) _header(context) else _selectionBar(),
        if (sharing != null) _sharingBar(sharing),
        if (_pin case final item?) _pinnedBar(item),
        // Lay out the keyboard and composer first. A large security warning
        // must remain visible and scrollable without pushing actions offscreen.
        Expanded(
          child: LayoutBuilder(
            builder: (context, bounds) {
              final warning = banner;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (warning != null)
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight:
                            bounds.maxHeight *
                            (!compactPreviews || previews.isEmpty ? .70 : .40),
                      ),
                      child: SingleChildScrollView(
                        primary: false,
                        child: _banner(context, c, warning),
                      ),
                    ),
                  Expanded(
                    child: _log(
                      context,
                      c,
                      visible,
                      received == null
                          ? null
                          : ChatPoint.checked(
                              received.lat,
                              received.lon,
                              received.accuracy,
                            ),
                    ),
                  ),
                  // Keep dismissal and transfer actions reachable above the
                  // keyboard even when a quote and media are staged together.
                  if (compactPreviews && previews.isNotEmpty)
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight:
                            bounds.maxHeight * (warning == null ? .90 : .50),
                      ),
                      child: SingleChildScrollView(
                        primary: false,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          children: previews,
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
        if (!compactPreviews) ...previews,
        if (_selected.isNotEmpty)
          const SafeArea(top: false, child: SizedBox(height: 8))
        else if (isGroup && !_mayPost)
          SafeArea(
            top: false,
            child: RCard(
              children: [
                RRow(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          RLabel(
                            t(
                              chat!.excluded
                                  ? 'memberExited'
                                  : chat!.recoveringAuthority
                                  ? 'recoverOwner'
                                  : 'modVisitor',
                            ),
                          ),
                          RHint(t('modRead')),
                          if (chat!.mutedUntil(st.profile?.ripploId) >
                              DateTime.now().millisecondsSinceEpoch)
                            RHint(
                              '${t("modExpires")} ${restrictionTime(chat!.mutedUntil(st.profile?.ripploId))}',
                            )
                          else if (chat!.posting != 'all')
                            RHint(t('post_${chat!.posting}')),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          )
        else
          _composer(context, c, shortPanel),
      ],
    );
    return PopScope(
      canPop: !_hasOverlay && _dialAttempt == null,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && _dialAttempt != null) {
          setState(() => _dialAttempt = null);
          return;
        }
        if (!popped && !ui.hasSheet && viewer == null) _dismissComposer();
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          page,
          if (_dialAttempt != null && st.call == null && !st.lockedCall &&
              widget.lock?.locked != true)
            ColoredBox(
              color: const Color(0xff17191f),
              child: SafeArea(
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  CallGlyph(_dialVideo ? CallSymbol.video : CallSymbol.mic,
                      const Color(0xff93b8ff), size: 46),
                  const SizedBox(height: 24),
                  Text(name, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 26, color: Color(0xffffffff))),
                  const SizedBox(height: 10),
                  Text(t('callConnecting'),
                      style: const TextStyle(fontSize: 17, color: Color(0xffbfcae2))),
                  const SizedBox(height: 48),
                  DecoratedBox(
                    decoration: const BoxDecoration(
                        shape: BoxShape.circle, color: Color(0xffc93642)),
                    child: RIconBtn(icon: LucideIcons.x, label: t('cancel'),
                        onTap: () => setState(() => _dialAttempt = null)),
                  ),
                ]),
              ),
            ),
          if (tool == 'message') _actionOverlay(),
          if (tool == 'forward') _forwardSheet(),
          if (tool == 'reactionDetails') _reactionDetails(_actionMessage!),
          if (tool == 'messageInfo' ||
              tool == 'reactionPicker' ||
              tool == 'deleteMessage')
            _detailSheet(),
          if (viewer case final m?)
            ChatMediaViewer(
              message: m,
              album: _viewingAlbum,
              onViewed: _viewedMedia,
              close: () => setState(_closeViewer),
            ),
          if (_xfPending.isNotEmpty && tool == 'xftpConfirm')
            RSheet(
              label: t('xftpConfirm'),
              onDismiss: () => showTool(null),
              children: [
                RSheetTitle(t('xftpConfirm')),
                for (final pick in _xfPending)
                  Text(
                    '${pick.name} · ${fileSizeLabel(pick.size)}'
                    '${pick.size > xftpLimit ? ' · ${t('xftpParts', {'n': api.core.xftp.partCount(pick.peer, pick.size, resume: _xfResumeAnchor)})}' : ''}',
                    style: _s(context, 15, c.text),
                  ),
                Text(t('xftpHint'), style: _s(context, 14, c.text2)),
                if (_xfPending.any((pick) => pick.size > xftpLimit)) ...[
                  Text(t(_xfResumeAnchor == null ? 'xftpPartsHint' : 'xftpResumeHint'),
                      style: _s(context, 14, c.text2)),
                  Row(children: [
                    Expanded(child: Text(t('xftpAuto231'), style: _s(context, 14, c.text))),
                    RSwitch(value: _retainXftp, label: t('xftpAuto231'),
                        onChanged: (v) => setState(() => _retainXftp = v)),
                  ]),
                  Text(t('xftpAutoHint231'), style: _s(context, 13, c.text2)),
                ],
                const SizedBox(height: 12),
                RSheetActions(
                  children: [
                    RBtn(
                      text: t('cancel'),
                      kind: RBtnKind.ghost,
                      onTap: () => showTool(null),
                    ),
                    RBtn(
                      text: t('send'),
                      icon: LucideIcons.send,
                      onTap: () => fire(_sendXftp()),
                    ),
                  ],
                ),
              ],
            ),
          if (tool == 'fileRoute')
            RSheet(
              label: t('documentLabel'),
              onDismiss: () => showTool(null),
              children: [
                RActionHeader(
                  t('documentLabel'),
                  () => showTool(null),
                  t('cancel'),
                ),
                RCard(
                  marginBottom: 0,
                  children: [
                    REntry(
                      fileIcon,
                      t('xftpSend'),
                      subtitle: RHint(t('xftpOfflineHint')),
                      opens: true,
                      onTap: () {
                        showTool(null);
                        fire(_pickXftp());
                      },
                    ),
                    REntry(
                      LucideIcons.send,
                      t('xftpDirect'),
                      iconColor: c.ok,
                      subtitle: RHint(t('xftpDirectHint')),
                      opens: true,
                      onTap: () {
                        showTool(null);
                        fire(pickDocument());
                      },
                    ),
                  ],
                ),
              ],
            ),
          if (tool == 'shared' && isGroup) _sharedSheet(),
          if (tool == 'search') _searchSheet(),
          if (tool == 'emoji') EmojiSheet(text, () => showTool(null)),
          if (tool == 'security' &&
              !st.lockedCall &&
              !st.devCrypto &&
              widget.lock?.locked != true)
            SessionKeyBadge.beside(
              const SizedBox.shrink(),
              id: id,
              chat: chat,
              contact: contact,
              core: _callCore,
              close: () => showTool(null),
              profile: () {
                showTool(isGroup ? 'group' : null);
                if (!isGroup) widget.onOpenContact?.call(id);
              },
            ),
          if (tool == 'group' && isGroup)
            GroupOptions(
              chat!,
              st,
              text,
              () => showTool(null),
              core: widget.live ? _callCore : null,
              decorateTitle: _sessionTitle,
              onSearch: () => showTool('search'),
              onShared: () => showTool('shared'),
              onToggle: _option,
              onAlerts: (value) => _option('alerts', mode: value),
            ),
          if (tiny != null)
            RSheet(
              onDismiss: () {
                if (!tinyBusy) setState(() => tiny = null);
              },
              children: [
                RSheetTitle(t('meshPhoto')),
                RSheetText(name),
                Center(
                  child: Image.memory(
                    thumbnailPng(meshPixels(tiny)!),
                    width: 144,
                    height: 144,
                    filterQuality: FilterQuality.none,
                  ),
                ),
                RSheetText(t('tinyHint')),
                RBtn(text: t('send'), onTap: tinyBusy ? null : sendTiny),
                RBtn(
                  text: t('cancel'),
                  kind: RBtnKind.ghost,
                  onTap: tinyBusy ? null : () => setState(() => tiny = null),
                ),
              ],
            ),
          if (tool == 'liveMapIn' || tool == 'liveMapOut')
            Material(
              color: c.bg,
              child: SafeArea(
                child: Column(
                  children: [
                    RHdr(
                      children: [
                        RIconBtn(
                          icon: LucideIcons.chevronLeft,
                          label: t('back'),
                          onTap: () => showTool(null),
                        ),
                        Expanded(
                          child: Text(
                            "${t('contactsTab')} · ${t('chatLive')}",
                            style: rs(context, RipploText.titleLarge),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                    if (sharing != null) _sharingBar(sharing),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: ListenableBuilder(
                          listenable: Listenable.merge([st, sharing]),
                          builder: (context, _) => LiveContactsMap(
                            state: st,
                            visible: _locationAllowed,
                            initialPeer: tool == 'liveMapOut' ? 'me' : id,
                            local: sharing,
                            full: true,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (tool == 'location')
            AttachmentSheet(
              key: ValueKey((id, identity)),
              startLive:
                  identity != null &&
                      _locationAllowed &&
                      sharing?.active != true
                  ? (minutes) => _startLocation(minutes, identity)
                  : null,
              recipient: name,
              locationOnly: true,
              dismiss: () => showTool(null),
              pickMedia: () {},
              sendPoint: (point) => fire(sendPoint(point)),
            ),
        ],
      ),
    );
  }

  Widget _sessionTitle(Widget title) {
    if (widget.lock?.locked == true || st.lockedCall || st.devCrypto) {
      return title;
    }
    final enabled =
        widget.callCore != null || (widget.live && Platform.isAndroid);
    return SessionKeyBadge.beside(
      title,
      id: id,
      chat: chat,
      contact: contact,
      core: enabled ? _callCore : null,
      open: enabled ? () => showTool('security') : null,
    );
  }

  Widget _systemEvent(BuildContext context, Msg m) {
    final c = context.rc;
    final record = m['callRecord'];
    if (record is! Map ||
        record['video'] is! bool ||
        record['ms'] is! int ||
        !const {'in', 'out'}.contains(record['dir']) ||
        !const {
          'ended',
          'declined',
          'cancelled',
          'missed',
          'lost',
          'busy',
          'noanswer',
          'mic',
          'unreachable',
        }.contains(record['reason'])) {
      return _FracText(
        m.text ?? '',
        _s(context, 12, c.warn),
        16.8,
        center: true,
        dy: -.5,
      );
    }
    final video = record['video'] == true,
        incoming = record['dir'] == 'in',
        missed = record['reason'] == 'missed';
    final duration = record['ms'] as int;
    final ink = missed ? Color.lerp(c.danger, c.text, .22)! : c.text2;
    final line = callSummary(
      group: isGroup,
      video: video,
      direction: record['dir'],
      reason: record['reason'],
      ms: duration,
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Lucide(
          callDirection(missed: missed, incoming: incoming),
          size: 15,
          color: ink,
        ),
        const SizedBox(width: 5),
        if (video)
          CallGlyph(CallSymbol.video, ink, size: 15)
        else
          Lucide(LucideIcons.phone, size: 15, color: ink),
        const SizedBox(width: 7),
        Flexible(
          child: Text(
            line,
            style: _s(context, 12, ink),
            textAlign: TextAlign.center,
          ),
        ),
      ],
    );
  }

  Widget _header(BuildContext context) {
    final who = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: isGroup
          ? () => showTool('group')
          : () => widget.onOpenContact?.call(id),
      child: Semantics(
        button: true,
        enabled: true,
        label: t(isGroup ? 'groupOptions' : 'contactInfo'),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Avatar(
              name: name,
              photo: isGroup ? chat?.groupPhoto : contact?.avatar,
              size: 40,
              group: isGroup,
            ),
            const SizedBox(width: 10),
            Flexible(
              child: _sessionTitle(
                Text(
                  name,
                  style: rs(
                    context,
                    RipploText.titleMedium,
                  ).copyWith(fontWeight: FontWeight.w600),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ],
        ),
      ),
    );
    final identity = <Widget>[
      RIconBtn(
        icon: LucideIcons.chevronLeft,
        size: 24,
        stroke: 2,
        label: t('back'),
        onTap: _hasOverlay ? _dismissComposer : widget.onBack,
      ),

      Expanded(
        child: Align(alignment: Alignment.centerLeft, child: who),
      ),
    ];
    final groupCallsAvailable =
        isGroup &&
        (widget.live || widget.callCore != null) &&
        chat?['announcements'] != true &&
        chat?.role(st.profile?.ripploId) != 'visitor' &&
        (chat?.members?.length ?? 0) >= 2;
    final actions = <Widget>[
      RIconBtn(
        icon: LucideIcons.search,
        size: 24,
        label: t('search'),
        onTap: () {
          query = '';
          showTool('search');
        },
      ),
      if (groupCallsAvailable) ...[
        RIconBtn(
          icon: LucideIcons.phone,
          size: 24,
          stroke: 2,
          label: t('gcVoice'),
          onTap: () => pickParticipants(context, _callCore, id, false),
        ),
        RIconBtn(
          label: t('gcVideo'),
          onTap: () => pickParticipants(context, _callCore, id, true),
          child: CallGlyph(CallSymbol.video, context.rc.text, size: 22),
        ),
      ],
      // Group settings also open from the avatar and title.
      if (isGroup && !groupCallsAvailable)
        RIconBtn(
          icon: groupMenuIcon,
          label: t('groupMenu'),
          onTap: () => showTool('group'),
        ),
      if (canCall) ...[
        RIconBtn(
          icon: LucideIcons.phone,
          size: 24,
          stroke: 2,
          label: t('callAction'),
          onTap: st.call == null ? () => fire(call()) : null,
        ),
        RIconBtn(
          label: t('videoCall'),
          onTap: st.call == null ? () => fire(call(video: true)) : null,
          child: CallGlyph(CallSymbol.video, context.rc.text, size: 22),
        ),
      ],
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: LayoutBuilder(
        builder: (context, bounds) {
          final hasBadge =
              widget.lock?.locked != true && !st.lockedCall && !st.devCrypto;
          final reserve =
              kIconBtn +
              50 +
              (hasBadge ? 92 : 0) +
              MediaQuery.textScalerOf(context).scale(40);
          if (bounds.maxWidth - actions.length * kIconBtn < reserve) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(children: identity),
                Wrap(alignment: WrapAlignment.spaceEvenly, children: actions),
              ],
            );
          }
          return Row(children: [...identity, ...actions]);
        },
      ),
    );
  }

  double _w(String s, TextStyle st) {
    final tp = TextPainter(
      text: TextSpan(text: s, style: st),
      textScaler: MediaQuery.textScalerOf(context),
      textDirection: TextDirection.ltr,
    )..layout();
    final w = tp.width;
    tp.dispose();
    return w;
  }

  Widget _banner(BuildContext context, RipploColors c, String kind) {
    final col = kind == 'red' ? c.danger : c.warn;
    final pv = contact?.peerVerified;
    final p = _s(context, 13, c.text);
    final btn = _s(context, 13, c.text, w: FontWeight.w600);
    final texts = [
      kind == 'red' ? t('conflictWarning') : t('unverifiedWarning'),
      if (pv != null)
        t('peerVerified', {
          'name': contact!.name,
          'method': t('method_${pv['level']}'),
        }),
    ];
    final labels = [
      t('verifyQr'),
      t('retryMesh'),
      if (kind == 'amber') t('imSure'),
    ];
    final double basis = math.max(
      texts.map((x) => _w(x, p)).reduce(math.max),
      labels.map((x) => 24 + _w(x, btn)).reduce((x, y) => x + y) +
          6 * (labels.length - 1),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Semantics(
        liveRegion: true,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: col.withValues(alpha: .16),
            borderRadius: BorderRadius.circular(14),
          ),
          child: LayoutBuilder(
            builder: (context, bc) {
              final avail = bc.maxWidth - 10;
              final iconW = (20 * math.min(1.0, avail / (20 + basis)))
                  .toDouble();
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: iconW,
                    height: 20,
                    child: Center(
                      child: Lucide(
                        LucideIcons.shieldAlert,
                        size: iconW,
                        color: col,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final x in texts)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: _FracText(x, p, 18.2, dy: -.5),
                          ),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            IntrinsicWidth(
                              child: RBtn(
                                text: labels[0],
                                sm: true,
                                kind: RBtnKind.ghost,
                                onTap: () =>
                                    ui.add = AddRequest(mode: 'verify', id: id),
                              ),
                            ),
                            IntrinsicWidth(
                              child: RBtn(
                                text: labels[1],
                                sm: true,
                                kind: RBtnKind.ghost,
                                onTap: () => fire(retryMesh()),
                              ),
                            ),
                            if (kind == 'amber')
                              IntrinsicWidth(
                                child: RBtn(
                                  text: labels[2],
                                  sm: true,
                                  kind: RBtnKind.ghost,
                                  onTap: sure,
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _lockLine(BuildContext context, RipploColors c) {
    final dev = st.devCrypto;
    final color = dev ? c.danger : c.text2;
    return Align(
      alignment: Alignment.center,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(0, 4, 0, 8),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 17.8),
          child: Center(
            widthFactor: 1,
            child: _u(
              .5,
              Text.rich(
                TextSpan(
                  children: [
                    WidgetSpan(
                      alignment: PlaceholderAlignment.baseline,
                      baseline: TextBaseline.alphabetic,
                      child: Lucide(
                        dev ? LucideIcons.shieldAlert : LucideIcons.lock,
                        size: 13,
                        color: color,
                      ),
                    ),
                    TextSpan(
                      text: ' ${dev ? t('devCryptoWarn') : t('encryptedLine')}',
                    ),
                  ],
                ),
                textAlign: TextAlign.center,
                style: _s(context, 12, color, w: dev ? FontWeight.w600 : null),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _dayChip(BuildContext context, RipploColors c, int ts) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: Center(
      child: Text(
        dayLabel(ts),
        style: rs(context, RipploText.bodySmall, c.text2),
      ),
    ),
  );

  Widget _log(
    BuildContext context,
    RipploColors c,
    List<Msg> list,
    ChatPoint? received,
  ) {
    return LayoutBuilder(
      builder: (context, bc) {
        final colors = isGroup
            ? groupAuthorColors([
                ?st.profile?.ripploId,
                ...?chat?.members?.whereType<String>(),
              ], c)
            : const <String, Color>{};
        final items = <Widget>[_lockLine(context, c)];
        final page = _window;
        final start = page == null
            ? math.max(0, list.length - historyLimit)
            : 0;
        final shown = list.skip(start).map((m) => m.id).toSet();
        keys.removeWhere((id, _) => !shown.contains(id));
        _albumHosts.clear();
        _groupXftp(list.skip(start));
        _albumLastTiles.removeWhere((key, _) => !shown.contains(key));
        _expandedAlbums.retainAll(shown);
        if (_pageError) {
          items.add(
            RBtn(
              text: "${t('historyFailed')} · ${t('retry')}",
              kind: RBtnKind.ghost,
              onTap: () => fire(_open()),
            ),
          );
        }
        if (page != null && page.earlier) {
          items.add(
            RBtn(
              text: t('olderMessages'),
              kind: RBtnKind.ghost,
              onTap: () {
                if (!_pageBusy) fire(_open(before: page.ids.firstOrNull));
              },
            ),
          );
        }
        if (start > 0) {
          items.add(
            RBtn(
              text: t('olderMessages'),
              kind: RBtnKind.ghost,
              onTap: () {
                final offset = scroll.offset;
                final extent = scroll.position.maxScrollExtent;
                setState(() => historyLimit += 50);
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted && scroll.hasClients) {
                    scroll.jumpTo(
                      offset + scroll.position.maxScrollExtent - extent,
                    );
                  }
                });
              },
            ),
          );
        }
        int? lastShown;
        for (var i = start; i < list.length; i++) {
          final m = list[i];
          final host = _xfHosts[m.id];
          if (host != null && host != m.id && !_xfExpanded.contains(host)) {
            continue;
          }
          if (lastShown == null || !_sameDay(lastShown, m.ts)) {
            items.add(_dayChip(context, c, m.ts));
          }
          lastShown = m.ts;
          if (m.from == 'system') {
            items.add(
              Align(
                alignment: Alignment.center,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: _systemEvent(context, m),
                ),
              ),
            );
          } else {
            bool adjacent(Msg other) =>
                other.from == m.from &&
                (m.ts - other.ts).abs() <=
                    const Duration(minutes: 5).inMilliseconds &&
                _sameDay(m.ts, other.ts);
            final batch = albumAt(list, i);
            final grouped =
                _selected.isEmpty &&
                batch.isNotEmpty &&
                batch.every(
                  (e) =>
                      _sameDay(e.ts, m.ts) &&
                      !_reactions.containsKey(e.id) &&
                      chat?.change(e.id) == null,
                );
            if (grouped) {
              for (final media in batch) {
                _albumHosts[media.id] = batch.last.id;
              }
            }
            final end = grouped ? i + batch.length - 1 : i;
            items.add(
              _msg(
                context,
                c,
                grouped ? batch.last : m,
                bc.maxWidth * .84,
                album: grouped ? batch : null,
                authorColor:
                    rankColor(chat?.role(m.from) ?? 'member', c.light) ??
                    (chat?.revision == 0 ? colors[m.from] : null),
                above: i > start && adjacent(list[i - 1]),
                belowSame: end + 1 < list.length && adjacent(list[end + 1]),
              ),
            );
            i = end;
          }
        }
        if (page != null && page.later) {
          items.add(
            RBtn(
              text: t('newerMessages'),
              kind: RBtnKind.ghost,
              onTap: () {
                if (!_pageBusy) fire(_open(after: page.ids.lastOrNull));
              },
            ),
          );
          items.add(
            RBtn(
              text: t('latestMessages'),
              kind: RBtnKind.ghost,
              onTap: () => fire(_open()),
            ),
          );
        }
        if (page?.later != true) {
          if (received != null) {
            items.add(
              LiveMapCard(
                received,
                key: ValueKey('live-in-$id'),
                openContacts: () => showTool('liveMapIn'),
                outgoing: false,
              ),
            );
          }
          final session = _liveSession;
          if (session != null && session.active) {
            items.add(
              ListenableBuilder(
                key: ValueKey('live-out-$id'),
                listenable: session,
                builder: (context, _) {
                  final point = session.sharedPoint;
                  if (point == null) {
                    return const SizedBox.shrink();
                  }
                  return LiveMapCard(
                    point,
                    outgoing: true,
                    openContacts: () => showTool('liveMapOut'),
                  );
                },
              ),
            );
          }
        }
        if (typers.isNotEmpty) items.add(_typing(context, c));
        return OverflowBox(
          minWidth: bc.maxWidth + 32,
          maxWidth: bc.maxWidth + 32,
          minHeight: bc.maxHeight,
          maxHeight: bc.maxHeight,
          child: NotificationListener<ScrollMetricsNotification>(
            onNotification: _onMetrics,
            child: NotificationListener<ScrollNotification>(
              onNotification: _onScroll,
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: () {
                  focus.unfocus();
                  _closePanel();
                },
                child: SingleChildScrollView(
                  controller: scroll,
                  physics: _HistoryPhysics(_readingOffset),
                  child: Padding(
                    key: _historyBody,
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: gapped(items, 4, vertical: true),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _typing(BuildContext context, RipploColors c) => Align(
    alignment: Alignment.centerLeft,
    child: Semantics(
      liveRegion: true,
      label: t('typing'),
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: c.surface2,
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(18),
            topRight: Radius.circular(18),
            bottomRight: Radius.circular(18),
            bottomLeft: Radius.circular(6),
          ),
        ),
        child: Center(
          widthFactor: 1,
          child: RTypingDots(freeze: widget.typingFreeze),
        ),
      ),
    ),
  );

  Widget _msg(
    BuildContext context,
    RipploColors c,
    Msg m,
    double maxW, {
    List<Msg>? album,
    required Color? authorColor,
    required bool above,
    required bool belowSame,
  }) {
    final out = m.from == 'me';
    final fg = out ? c.onAction : c.text;
    final swipeHere = offsetId == m.id && offsetX != 0;
    final restHere = offsetId == m.id && offsetRest;
    final status = m.status;
    final Widget? below;
    if (out &&
        !m.awaitingRelay &&
        (status == 'out_of_range' || status == 'failed')) {
      below = Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 15.4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: gapped([
              Lucide(LucideIcons.cloudOff, size: 14, color: c.danger),
              Flexible(
                child: _u(
                  0.5,
                  Text(
                    m.retryPaused
                        ? t('outPaused')
                        : m.attachmentMissing
                        ? t('mediaMissing')
                        : m.att?.kind == 'file' && m.total == 1
                        ? t('documentPending')
                        : status == 'failed'
                        ? t('status_failed')
                        : widget.live && !isGroup &&
                            _callCore.mobile.selected(m.chatId) &&
                            m.undelivered?.contains(m.chatId) == true
                        ? t(_callCore.mobile.pendingReason(m.chatId, m))
                        : (groupLabel(m) ?? t('outOfMeshRange')),
                    style: _s(context, 11, c.danger),
                  ),
                ),
              ),
              Pressable(
                label: t('retry'),
                radius: kRadiusPill,
                onTap: () => fire(api.retry(m.id)),
                builder: (context, pressed) => AnimatedOpacity(
                  duration: motion(context, kMotion),
                  opacity: pressed ? .6 : 1,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 8,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: gapped([
                        Lucide(
                          LucideIcons.refreshCw,
                          size: 14,
                          color: c.danger,
                        ),
                        Text(
                          t('retry'),
                          style: _s(context, 13, c.danger, w: FontWeight.w600),
                        ),
                      ], 4),
                    ),
                  ),
                ),
              ),
            ], 8),
          ),
        ),
      );
    } else if (out && shown == m.id) {
      below = _deliveryPanel(m);
    } else {
      below = null;
    }
    const end = Radius.circular(20);
    const joined = Radius.circular(8);
    final radius = BorderRadius.only(
      topLeft: !out && above ? joined : end,
      topRight: out && above ? joined : end,
      bottomLeft: !out && belowSame ? joined : end,
      bottomRight: out && belowSame ? joined : end,
    );
    final buzz =
        m['buzz'] == true &&
        m.text == buzzText &&
        m.att == null &&
        chat?.change(m.id) == null &&
        !m.unsent;
    Widget bubble = _SnapBox(
      color: buzz
          ? Color.alphaBlend(const Color(0x243e167c), c.surface2)
          : out
          ? c.action
          : c.surface2,
      radius: buzz ? BorderRadius.circular(20) : radius,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: DefaultTextStyle(
          style: rs(context, RipploText.chatBody, fg),
          child: IntrinsicWidth(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (isGroup && !out)
                  GroupAuthor(
                    authorOf(m),
                    authorColor,
                    glow: ['admin', 'moderator'].contains(chat?.role(m.from)),
                  ),
                if (chat?.change(m.id) case final Map event)
                  RHint(
                    t('modEdited', {
                      'rank': t(
                        event['rank'] == 'admin' ? 'creator' : 'role_moderator',
                      ),
                      'name': event['actor'] == st.profile?.ripploId
                          ? st.profile!.name
                          : groupMemberName(st, chat!, event['actor']),
                    }),
                  ),
                ..._bubbleKids(context, c, m, fg, out, album),
              ],
            ),
          ),
        ),
      ),
    );
    if (flashId == m.id) {
      bubble = TweenAnimationBuilder<double>(
        key: ValueKey(flashSeq),
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 1200),
        builder: (context, t, child) {
          final a = t < .6 ? 1.0 : 1 - Curves.ease.transform((t - .6) / .4);
          return DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: radius,
              boxShadow: [
                BoxShadow(
                  color: c.accent.withValues(alpha: a),
                  spreadRadius: 3,
                ),
              ],
            ),
            child: child,
          );
        },
        child: bubble,
      );
    }
    final key = keys.putIfAbsent(m.id, GlobalKey.new);
    final moving = AnimatedContainer(
      duration: motion(
        context,
        restHere ? const Duration(milliseconds: 180) : Duration.zero,
      ),
      curve: Curves.ease,
      transform: Matrix4.translationValues(
        offsetId == m.id ? offsetX : 0,
        0,
        0,
      ),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => toggleStatus(m),
        onSecondaryTap: () => _showActions(m),
        child: bubble,
      ),
    );
    final row = Align(
      alignment: out ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxW),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            GestureDetector(
              key: key,
              behavior: HitTestBehavior.opaque,
              onLongPress: () => _longPressMessage(m),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: out
                    ? CrossAxisAlignment.end
                    : CrossAxisAlignment.start,
                children: [
                  moving,
                  if (_reactions[m.id] case final reactions?)
                    _reactionBar(m, reactions, c),
                  ?below,
                ],
              ),
            ),
            if (swipeHere)
              Positioned(
                left: offsetX < 0 ? null : -30,
                right: offsetX < 0 ? -30 : null,
                top: 0,
                bottom: 0,
                child: Center(
                  child: Opacity(
                    opacity: math.min(1, offsetX.abs() / _swipe),
                    child: Lucide(LucideIcons.reply, size: 20, color: c.text2),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    if (tool == 'message' && _actionMessage?.id == m.id) {
      return Opacity(opacity: 0, child: row);
    }
    if (_selected.isNotEmpty) return _selectionRow(m, row, c);
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (e) => onDown(e, m),
      onPointerMove: onMove,
      onPointerUp: (_) => endDrag(true),
      onPointerCancel: (_) => endDrag(false),
      child: row,
    );
  }

  List<Widget> _bubbleKids(
    BuildContext context,
    RipploColors c,
    Msg m,
    Color fg,
    bool out,
    List<Msg>? album,
  ) {
    final kids = <Widget>[];
    final re = (album?.first ?? m).re;
    // Rebuild even older quotes from this conversation, never from a
    // sender-supplied preview stored by a previous version.
    final original = _originals[re?['mid']];
    if (re != null &&
        original != null &&
        original.id != m.id &&
        original.chatId == m.chatId &&
        (original.from == 'me' ? st.profile?.ripploId : original.from) ==
            re['who']) {
      final rt = ChatPoint.parse(original.text) != null
          ? t('location')
          : meshPixels(original.text) != null
          ? t('meshPhoto')
          : js.cut(original.text ?? '', 0, reText);
      kids.add(
        GestureDetector(
          onTap: () => jump(re['mid']),
          child: Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: Container(
                color: fg.withValues(alpha: .12),
                child: IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(width: 3, color: fg),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _FracText(
                                whoName(re['who']),
                                _s(
                                  context,
                                  12,
                                  fg.withValues(alpha: .85),
                                  w: FontWeight.w700,
                                ),
                                16.8,
                                dy: -1,
                              ),
                              _FracText(
                                rt.isNotEmpty
                                    ? rt
                                    : kindLabel(original.att?.kind),
                                _s(context, 12, fg.withValues(alpha: .75)),
                                16.8,
                                maxLines: 2,
                                dy: -1,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }
    final att = m.att;
    final series = _xfCards[m.id];
    if (series != null) {
      kids.add(_xfCard(m, series, fg));
      if (!_xfExpanded.contains(m.id)) return kids;
    }
    if (album != null) {
      kids.add(
        MediaAlbumGrid(
          items: album,
          expanded: _expandedAlbums.contains(m.id),
          expand: () => setState(() => _expandedAlbums.add(m.id)),
          tileKey: (item) => item.id == m.id
              ? _albumLastTiles.putIfAbsent(item.id, GlobalKey.new)
              : keys.putIfAbsent(item.id, GlobalKey.new),
          actions: _longPressMessage,
          open: (item) => openMedia(item, album: album),
        ),
      );
      kids.add(const SizedBox(height: 4));
    } else if (att != null &&
        att.kind == 'file' &&
        (m['deliveryRoute'] == 'xftp' || m['localFile'] != null)) {
      final invalid = m['xfInvalid'] == true;
      final missing = invalid || (m['xfDetached'] == true &&
          m['xfSaved'] != true && m['localFile'] == null);
      final request = missing && m.from == id && widget.live && !m.unsent;
      final unavailable = t(invalid ? 'xftpDamaged' : 'xftpDetached');
      final action = m.status == 'xftpUnknown'
          ? 'retry'
          : m.from == 'me' || m['xfSaved'] == true
          ? 'documentSave'
          : m['xfDownloading'] == true
          ? 'xftpDownloading'
          : m['xfFailed'] == true
          ? 'retry'
          : 'xftpGet';
      kids.add(
        DocumentBubble(
          att,
          fg,
          request ? () => _draftFileRequest(m)
              : missing ? null : () => fire(_openXftp(m)),
          actionLabel: request
              ? '$unavailable · ${t('xftpRequestResend')}'
              : missing ? unavailable
              : m['localFile'] != null
              ? t('documentSave')
              : 'XFTP · ${t(action)}',
        ),
      );
      if (widget.live && !missing && m['xfPart'] != null &&
          (m.from == 'me' || m['xfSaved'] == true)) {
        final part = XftpPart.parse(
          m['xfPart'], m.id.split('.').last, att['name'], att.size,
        );
        if (part != null) {
          kids.add(RBtn(
            kind: RBtnKind.ghost,
            text: t('xftpCombine', {'size': fileSizeLabel(part.total)}),
            onTap: () => fire(_openXftp(m, combine: part)),
          ));
        }
      }
      if (widget.live && m['deliveryRoute'] == 'xftp') {
        final sample = api.core.xftp.progress(m);
        if (sample != null) {
          kids.add(Text([
            '${sample.percent}%',
            if (sample.speed > 0) '${fileSizeLabel(sample.speed)}/s',
            if (sample.seconds case final int eta)
              t('streamEta', {'time': transferTime(eta)}),
          ].join(' · '), style: _s(context, 12, fg)));
        }
      }
      if (!missing && m.from == 'me' && m.status != 'delivered') {
        kids.add(Text(t('status_${m.status}'), style: _s(context, 12, fg)));
      }
    } else if (att != null && ((m.attachmentMissing && m['duplicateRemoved'] == true) ||
        (m.from == id && (m.attachmentMissing || _absentAttachment == (m.id, att.attId))))) {
      kids.add(Text(t('mediaMissing'), style: _s(context, 13, fg)));
      if (widget.live && !m.unsent && m.from == id && !isGroup) {
        kids.add(RBtn(text: t('xftpRequestResend'), kind: RBtnKind.ghost,
            onTap: () => _draftFileRequest(m)));
      }
    } else if (att != null && att.kind == 'file') {
      kids.add(
        DocumentBubble(
          att,
          fg,
          () => fire(saveDocument(att)),
          play: chatVideoMime(att) == null ? null : () => openMedia(m),
        ),
      );
    } else if (att != null && att.kind == 'image' && att.bytes != null) {
      kids.add(
        Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: GestureDetector(
              onTap: () => openMedia(m),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: 240,
                    maxHeight: 240,
                  ),
                  child: Image.memory(
                    att.bytes!,
                    cacheWidth: 720,
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) =>
                        Text(t('mediaMissing'), style: _s(context, 13, fg)),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    } else if (att != null && att.kind == 'image' && att.attId != null) {
      kids.add(
        RBtn(
          text: t('photoMessage'),
          kind: RBtnKind.ghost,
          onTap: () async {
            final bytes = await api.core.readMedia(att).catchError((_) => null);
            if (!mounted || m.unsent) return;
            if (bytes == null) {
              toast(t('mediaMissing'));
              return;
            }
            att.bytes = bytes;
            openMedia(m);
          },
        ),
      );
    } else if (att != null &&
        att.kind == 'video' &&
        (att.bytes != null || att.attId != null)) {
      kids.add(
        Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: VideoBubble(
              key: ValueKey('v-${m.id}'),
              attachment: att,
              onTap: () => openMedia(m),
            ),
          ),
        ),
      );
    } else if (att != null && att.kind == 'voice') {
      final bars = voiceBars(m);
      final on = playing == m.id;
      kids.add(
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 190),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => fire(play(m)),
                child: Semantics(
                  button: true,
                  label: t(on ? 'pause' : 'play'),
                  child: Container(
                    width: 34,
                    height: 34,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: fg,
                      shape: BoxShape.circle,
                    ),
                    child: Lucide(
                      on ? LucideIcons.pause : LucideIcons.play,
                      size: 18,
                      color: out ? c.action : c.surface2,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: SizedBox(
                  height: 26,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      for (var k = 0; k < bars.length; k++) ...[
                        if (k > 0) const SizedBox(width: 2),
                        Flexible(
                          child: SizedBox(
                            width: 3,
                            height: bars[k],
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: fg.withValues(alpha: .7),
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _u(1, Text(dur(att.duration), style: _s(context, 12.5, fg))),
            ],
          ),
        ),
      );
    }
    if (att != null && out && !m.unsent && !m.attachmentMissing &&
        (m.waiting || m.status == 'sending') && m['torRequired'] != true) {
      final entries = m['nrFiles'];
      final entry = entries is Map ? entries[m.chatId] : null;
      if (entry is Map && entry['path'] == 'simplex') {
        final next = entry['next'], total = entry['parts'];
        if (next is int && total is int && next > 0 && next < total) {
          final until = entry['estimateUntil'], due = entry['due'];
          final time = js.now();
          final seconds = until is int && due is int && due > time
              ? (until - time) ~/ 1000 : 0;
          final eta = seconds < 1 ? '' : seconds < 60
              ? ' · ~${seconds}s' : ' · ~${(seconds + 59) ~/ 60} min';
          final label = locale.value == 'ro' ? 'Confirmat' : 'Confirmed';
          kids.add(Row(mainAxisSize: MainAxisSize.min, children: [
            CustomPaint(size: const Size.square(14),
                painter: _ConfirmedParts(next / total, fg)),
            const SizedBox(width: 6),
            Flexible(child: Text('$label ${next * 100 ~/ total}%$eta',
                maxLines: 1, overflow: TextOverflow.ellipsis,
                style: _s(context, 11, fg))),
          ]));
        }
      }
    }
    if (att != null && out && m.status == 'sending' && m.progress == 1) {
      kids.add(Text(t('documentConfirming'), style: _s(context, 11, fg)));
    }
    if (att != null && out && m['reusedChunks'] is int) {
      kids.add(
        Text(
          t('documentResumed', {'n': m['reusedChunks']}),
          style: _s(context, 11, fg),
        ),
      );
    }
    final point = m.att == null && chat?.change(m.id) == null
        ? ChatPoint.parse(m.text)
        : null;
    if (point != null) {
      final fix = m['pointFix'];
      final session = ChatLiveSession.of(st);
      Widget heading() {
        final here = session?.active == true ? session?.latest : null;
        return LocationHeading(
          icon: fix == 0 ? LucideIcons.foldedMap : locationPin,
          title: t(
            fix == 0
                ? 'pinnedPoint'
                : fix is int
                ? 'currentPoint'
                : 'location',
          ),
          color: fg,
          accuracy: fix is int && fix > 0 ? fix : null,
          distance: here == null ? null : direction(here, point).meters.round(),
        );
      }

      kids.add(
        LocationBubble(
          point,
          fg,
          heading: session == null
              ? heading()
              : ListenableBuilder(
                  listenable: session,
                  builder: (_, _) => heading(),
                ),
        ),
      );
    }
    if (m['buzz'] == true &&
        m.text == buzzText &&
        m.att == null &&
        chat?.change(m.id) == null) {
      kids.add(
        BuzzMessage(
          key: ValueKey(m.id),
          color: c.light ? const Color(0xff441778) : const Color(0xffeddcff),
          stamp: m.ts,
          meta: _meta(context, m, c.text),
        ),
      );
      return kids;
    }
    final symbol = m.att == null && isChatEmoji(m.text);
    if (symbol) {
      // The bubble stretches to its widest line. Keep the animated canvas
      // square even when a timestamp, author or receipt is wider than it.
      kids.add(Center(child: AnimatedSymbol(m.text!, key: ValueKey(m.id))));
      kids.add(const SizedBox(height: 5));
      kids.add(
        FittedBox(
          fit: BoxFit.scaleDown,
          child: _meta(context, m, fg, emoji: true),
        ),
      );
      return kids;
    }
    final pixels = m.att == null ? meshPixels(m.text) : null;
    if (pixels != null) {
      kids.add(
        Image.memory(
          thumbnailPng(pixels),
          width: 128,
          height: 128,
          filterQuality: FilterQuality.none,
          semanticLabel: t('meshPhoto'),
        ),
      );
    }
    final txt = point == null && pixels == null ? m.text : null;
    final linked = txt != null && ChatLink.scan(txt).isNotEmpty;
    if (linked) {
      kids.add(
        LinkedMessage(
          txt,
          fg,
          key: ValueKey(m.id),
          pool: widget.videoPreviews,
          autoVideo:
              chat?.change(m.id) == null &&
              !out &&
              !st.settings.askVideo &&
              st.settings.autoVideoPreview &&
              !js.truthy(contact?.request) &&
              (widget.live
                  ? !_callCore.internet.radioOnly
                  : widget.videoPreviews != null),
        ),
      );
    }
    if (album != null && !linked && txt != null && txt.isNotEmpty) {
      kids.add(Text(txt, style: rs(context, RipploText.chatBody, fg)));
    }
    kids.add(
      _Trail(
        span: album == null && !linked && txt != null && txt.isNotEmpty
            ? TextSpan(text: txt, style: rs(context, RipploText.chatBody, fg))
            : null,
        meta: _meta(context, m, fg, album: album),
      ),
    );
    return kids;
  }

  Widget _meta(
    BuildContext context,
    Msg m,
    Color fg, {
    bool emoji = false,
    List<Msg>? album,
  }) {
    final kids = <Widget>[
      Text(
        emoji || m.from == 'me' ? timeLabel(m.ts) : '${timeLabel(m.ts)} ',
        style: _s(context, 11, fg),
      ),
    ];
    if (m.from == 'me' && !m.unsent && !m.externalCopy) {
      final receipt = album == null ? m : albumReceipt(album);
      final progress = album == null ? m.progress : null;
      if (receipt.status == 'sending' &&
          m.att != null &&
          progress != null &&
          progress < 1) {
        kids.add(
          Text(' ${(progress * 100).floor()}%', style: _s(context, 11, fg)),
        );
      }
      kids.add(
        MessageReceipt(
          state: ReceiptState.forMessage(receipt),
          sending:
              widget.live && _animateReceipts && _onTop &&
              widget.lock?.locked != true && !st.lockedCall &&
              (receipt.status == 'sending' || receipt.status == 'encrypting'),
          color: fg,
          label: statusLabel(receipt),
        ),
      );
    }
    return Opacity(
      opacity: .75,
      child: SizedBox(
        height: emoji ? null : 15.4,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: kids,
        ),
      ),
    );
  }

  Widget _replyBar(BuildContext context, RipploColors c) {
    final r = replyTo!;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(14),
          border: c.outline,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Lucide(LucideIcons.reply, size: 18, color: c.text2),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  _u(
                    1,
                    Text(
                      authorOf(r),
                      style: _s(context, 12, c.text, w: FontWeight.w700),
                    ),
                  ),
                  _u(
                    1,
                    Text(
                      snippet(r),
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      style: _s(context, 12, c.text2),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            RIconBtn(
              icon: LucideIcons.x,
              size: 20,
              stroke: 2,
              color: c.text2,
              label: t('cancel'),
              onTap: () => setState(() => replyTo = null),
            ),
          ],
        ),
      ),
    );
  }

  Widget _stagedRow(BuildContext context, RipploColors c) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: SizedBox(
      height: 64,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: gapped([
            for (var i = 0; i < staged.length; i++)
              SizedBox(
                key: ObjectKey(staged[i]),
                width: staged[i].kind == 'file' ? 234 : 64,
                height: 64,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ColoredBox(color: c.surface2),
                      if (staged[i].kind == 'file')
                        Padding(
                          padding: const EdgeInsets.only(left: 10, right: 29),
                          child: Row(
                            children: [
                              Lucide(fileIcon, size: 24, color: c.accent),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      staged[i].name ?? t('documentLabel'),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: rs(
                                        context,
                                        RipploText.rowLabel,
                                        c.text,
                                      ),
                                    ),
                                    Text(
                                      staged[i].fileSize == null
                                          ? (staged[i].bytes == null
                                                ? t('documentLabel')
                                                : fileSizeLabel(
                                                    staged[i].bytes!.length,
                                                  ))
                                          : fileSizeLabel(staged[i].fileSize!),
                                      style: rs(
                                        context,
                                        RipploText.sub,
                                        c.text2,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        )
                      else
                        _thumb(staged[i]),
                      Positioned(
                        top: 3,
                        right: 3,
                        width: kIconBtn,
                        height: kIconBtn,
                        child: Pressable(
                          label: t('cancel'),
                          hint: '${i + 1}/${staged.length}',
                          onTap: () =>
                              setState(() => staged.removeAt(i).release()),
                          builder: (context, pressed) => Align(
                            alignment: Alignment.topRight,
                            child: Container(
                              width: 20,
                              height: 20,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: pressed
                                    ? const Color(0xE6000000)
                                    : const Color(0x99000000),
                                shape: BoxShape.circle,
                              ),
                              child: const Lucide(
                                LucideIcons.x,
                                size: 14,
                                color: Color(0xFFFFFFFF),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ], 8),
        ),
      ),
    ),
  );

  Widget _thumb(StagedMedia s) {
    if (s.kind == 'video') {
      return s.path == null
          ? const SizedBox.shrink()
          : _VideoThumb(path: s.path!);
    }
    final b = s.bytes;
    return b != null
        ? Image.memory(
            b,
            fit: BoxFit.cover,
            cacheWidth: 192,
            errorBuilder: missingPhotoThumbnail,
            gaplessPlayback: true,
          )
        : Image.file(
            File(s.path!),
            fit: BoxFit.cover,
            cacheWidth: 192,
            errorBuilder: missingPhotoThumbnail,
            gaplessPlayback: true,
          );
  }

  Widget _composer(BuildContext context, RipploColors c, bool shortPanel) {
    final mq = MediaQuery.of(context);
    final bottom = math.max(mq.padding.bottom, mq.viewInsets.bottom);
    final has = text.text.trim().isNotEmpty || staged.isNotEmpty;
    final len = text.text.length;
    final Widget row;
    if (rec) {
      row = Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: gapped([
          RIconBtn(
            icon: LucideIcons.x,
            size: 22,
            stroke: 2,
            label: t('cancel'),
            onTap: () => fire(stopRec(true)),
          ),
          Expanded(
            child: Container(
              constraints: const BoxConstraints(minHeight: 48),
              alignment: Alignment.center,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: gapped([
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: c.danger,
                      shape: BoxShape.circle,
                    ),
                  ),
                  Text(dur(recSec), style: _s(context, 15, c.text)),
                  Expanded(
                    child: SizedBox(
                      height: 28,
                      child: ClipRect(
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: gapped([
                            for (final h in liveBars)
                              Container(
                                width: 3,
                                height: h.toDouble(),
                                decoration: BoxDecoration(
                                  color: c.accent,
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                          ], 2),
                        ),
                      ),
                    ),
                  ),
                ], 8),
              ),
            ),
          ),
          _sendBtn(() => fire(stopRec(false))),
        ], 6),
      );
    } else {
      row = Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(child: _box(context, c, has)),
          if (!has && canCall && replyTo == null) ...[
            const SizedBox(width: 4),
            BuzzButton(
              key: const ValueKey('composer-buzz'),
              onTap: () => fire(_buzz()),
            ),
            const SizedBox(width: 4),
          ] else
            const SizedBox(width: 12),
          if (has && !shortPanel)
            _sendBtn(() => fire(send()))
          else if (!has)
            ComposerButton(
              ComposerIcon.plus,
              t('attachments'),
              _togglePanel,
              circle: true,
              key: const ValueKey('composer-plus'),
            ),
        ],
      );
    }
    final open = choosingAttachment && !rec;
    final freeHeight =
        mq.size.height -
        mq.padding.top -
        bottom -
        (shortPanel || staged.isEmpty ? 0 : 80) -
        (shortPanel || replyTo == null ? 0 : 64);
    final panelHeight = math.min(
      324.0,
      math.min(
        mq.size.width * .82,
        math.max(0.0, freeHeight - (mq.size.height < 500 ? 160 : 222)),
      ),
    );
    final showPanel = open && panelHeight >= 98;
    return Listener(
      onPointerMove: _voiceMove,
      onPointerUp: _voiceEnd,
      onPointerCancel: (event) => _voiceEnd(event, cancel: true),
      child: Padding(
        padding: EdgeInsets.only(bottom: bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (len >= 900)
              Align(
                alignment: Alignment.centerRight,
                child: Text(
                  '$len/${api.maxText}',
                  style: _s(
                    context,
                    11,
                    len >= api.maxText ? c.danger : c.text2,
                  ),
                ),
              ),
            if (rec && _holding)
              Text(
                '${t("voiceSlide")} · ${t("voiceLock")}',
                style: _s(context, 12, c.text2),
                textAlign: TextAlign.center,
              ),
            Padding(
              padding: EdgeInsets.only(top: 8, bottom: showPanel ? 16 : 8),
              child: row,
            ),
            if (showPanel)
              ComposerPanel(
                key: ValueKey(id),
                height: panelHeight,
                gallery: () => fire(pickFiles()),
                video: () => fire(pickFiles(videos: true)),
                slots: _maxStaged - staged.length,
                recent: (items) => fire(
                  pickFiles(
                    videos: items.length == 1 && items.first.video,
                    recent: items,
                  ),
                ),
                file: () {
                  _closePanel();
                  if (staged.length >= _maxStaged) {
                    toast(t('fileLimit'));
                    return;
                  }
                  if (widget.live &&
                      !isGroup &&
                      !mediaLocked &&
                      api.core.xftp.available(id)) {
                    showTool('fileRoute');
                  } else {
                    fire(pickDocument());
                  }
                },
                location: () => showTool('location'),
                tiny: isGroup || mediaLocked
                    ? null
                    : () {
                        _closePanel();
                        fire(pickTiny());
                      },
              ),
          ],
        ),
      ),
    );
  }

  Widget _sendBtn(VoidCallback onTap) => ComposerButton(
    ComposerIcon.send,
    t('send'),
    onTap,
    circle: true,
    key: const ValueKey('composer-send'),
  );

  Widget _box(BuildContext context, RipploColors c, bool has) {
    final style = rs(context, RipploText.chatBody);
    final compact = MediaQuery.sizeOf(context).height < 500;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      decoration: BoxDecoration(
        color: c.surface2,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          ComposerButton(ComposerIcon.emoji, 'Emoji', () => showTool('emoji')),
          const SizedBox(width: 5),
          Expanded(
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Material(
                type: MaterialType.transparency,
                child: TextField(
                  controller: text,
                  focusNode: focus,
                  minLines: 1,
                  maxLines: compact ? (choosingAttachment ? 1 : 2) : 5,
                  keyboardType: TextInputType.text,
                  textInputAction: TextInputAction.send,
                  textCapitalization: TextCapitalization.sentences,
                  onTap: _closePanel,
                  onChanged: onText,
                  onSubmitted: (_) {
                    fire(send());
                    focus.requestFocus();
                  },
                  style: style,
                  cursorColor: c.text,
                  decoration: InputDecoration(
                    isCollapsed: true,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(vertical: 11),
                    hintText: t('composeHint'),
                    hintMaxLines: 1,
                    hintStyle: style.copyWith(
                      color: c.light ? c.text2 : const Color(0xffc7c7cb),
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (has)
            ComposerButton(
              ComposerIcon.plus,
              t('attachments'),
              _togglePanel,
              key: const ValueKey('composer-plus'),
            )
          else ...[
            ComposerButton(
              ComposerIcon.camera,
              t('composeCamera'),
              () => fire(pickFiles(camera: true)),
              hold: () => fire(pickFiles(camera: true, videos: true)),
            ),
            Listener(
              onPointerDown: _voiceDown,
              child: ComposerButton(
                ComposerIcon.mic,
                t('recordVoice'),
                () => fire(startRec()),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

extension _Fallback on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}

class _FracText extends LeafRenderObjectWidget {
  const _FracText(
    this.text,
    this.style,
    this.lineHeight, {
    this.maxLines,
    this.center = false,
    this.dy = 0,
  });

  final String text;
  final TextStyle style;
  final double lineHeight;
  final int? maxLines;
  final bool center;
  final double dy;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderFracText(this, MediaQuery.textScalerOf(context));

  @override
  void updateRenderObject(BuildContext context, _RenderFracText r) =>
      r.update(this, MediaQuery.textScalerOf(context));
}

class _RenderFracText extends RenderBox {
  _RenderFracText(_FracText w, TextScaler scaler) {
    update(w, scaler);
  }

  late _FracText _w;
  late TextPainter _tp;

  void update(_FracText w, TextScaler scaler) {
    _w = w;
    markNeedsSemanticsUpdate();
    _tp = TextPainter(
      text: TextSpan(text: w.text, style: w.style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: w.maxLines,
      ellipsis: w.maxLines == null ? null : '…',
      textAlign: w.center ? TextAlign.center : TextAlign.start,
    );
    markNeedsLayout();
    markNeedsPaint();
  }

  @override
  double computeMaxIntrinsicWidth(double height) {
    _tp.layout();
    return _tp.width;
  }

  @override
  double computeMinIntrinsicWidth(double height) => 0;

  @override
  double computeMinIntrinsicHeight(double width) {
    _tp.layout(maxWidth: width);
    return _tp.computeLineMetrics().length * _w.lineHeight;
  }

  @override
  double computeMaxIntrinsicHeight(double width) =>
      computeMinIntrinsicHeight(width);

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    _tp.layout(maxWidth: constraints.maxWidth);
    final w = _w.center || constraints.hasTightWidth
        ? constraints.maxWidth
        : _tp.width;
    return constraints.constrain(
      Size(w, _tp.computeLineMetrics().length * _w.lineHeight),
    );
  }

  @override
  void performLayout() {
    size = computeDryLayout(constraints);
    _tp.layout(minWidth: size.width, maxWidth: size.width);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final lines = _tp.computeLineMetrics().length;
    final shift = (_w.lineHeight - _tp.height / lines) / 2 + _w.dy;
    _tp.paint(context.canvas, offset + Offset(0, shift));
  }

  @override
  void describeSemanticsConfiguration(SemanticsConfiguration config) {
    super.describeSemanticsConfiguration(config);
    config
      ..label = _w.text
      ..textDirection = TextDirection.ltr;
  }

  @override
  void dispose() {
    _tp.dispose();
    super.dispose();
  }
}

class _SnapBox extends SingleChildRenderObjectWidget {
  const _SnapBox({
    required this.color,
    required this.radius,
    required super.child,
  });

  final Color color;
  final BorderRadius radius;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderSnapBox(color, radius, MediaQuery.devicePixelRatioOf(context));

  @override
  void updateRenderObject(BuildContext context, _RenderSnapBox r) => r
    ..color = color
    ..radius = radius
    ..dpr = MediaQuery.devicePixelRatioOf(context);
}

class _RenderSnapBox extends RenderProxyBox {
  _RenderSnapBox(this._color, this._radius, this._dpr);

  Color _color;
  BorderRadius _radius;
  double _dpr;

  set color(Color v) {
    if (v == _color) return;
    _color = v;
    markNeedsPaint();
  }

  set radius(BorderRadius v) {
    if (v == _radius) return;
    _radius = v;
    markNeedsPaint();
  }

  set dpr(double v) {
    if (v == _dpr) return;
    _dpr = v;
    markNeedsPaint();
  }

  double _snap(double v) => (v * _dpr).round() / _dpr;

  @override
  void paint(PaintingContext context, Offset offset) {
    final g = localToGlobal(Offset.zero);
    final l = _snap(g.dx);
    final t = _snap(g.dy);
    final r = _snap(g.dx + size.width);
    final b = _snap(g.dy + size.height);
    final rect = Rect.fromLTRB(
      l - g.dx,
      t - g.dy,
      r - g.dx,
      b - g.dy,
    ).shift(offset);
    context.canvas.drawRRect(_radius.toRRect(rect), Paint()..color = _color);
    super.paint(context, offset);
  }
}

class _Trail extends SingleChildRenderObjectWidget {
  const _Trail({this.span, required Widget meta}) : super(child: meta);

  final TextSpan? span;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderTrail(span, MediaQuery.textScalerOf(context));

  @override
  void updateRenderObject(BuildContext context, _RenderTrail r) => r
    ..span = span
    ..scaler = MediaQuery.textScalerOf(context);
}

class _RenderTrail extends RenderBox
    with RenderObjectWithChildMixin<RenderBox> {
  _RenderTrail(this._span, this._scaler) {
    _rebuild();
  }

  static const double _gap = 10;
  static const double _top = 6;
  static const double _bottom = -4;

  TextSpan? _span;
  TextScaler _scaler;
  late TextPainter _tp;

  void _rebuild() {
    _tp = TextPainter(
      text: _span,
      textDirection: TextDirection.ltr,
      textScaler: _scaler,
    );
  }

  set span(TextSpan? v) {
    if (v == _span ||
        (v != null &&
            _span != null &&
            v.toPlainText() == _span!.toPlainText() &&
            v.style == _span!.style)) {
      return;
    }
    _span = v;
    _rebuild();
    markNeedsLayout();
    markNeedsSemanticsUpdate();
  }

  set scaler(TextScaler v) {
    if (v == _scaler) return;
    _scaler = v;
    _rebuild();
    markNeedsLayout();
  }

  RenderBox get _m => child!;
  bool get _hasText => _span != null;

  @override
  double computeMaxIntrinsicWidth(double height) {
    var t = 0.0;
    if (_hasText) {
      _tp.layout();
      t = _tp.width;
    }
    return t + _m.getMaxIntrinsicWidth(double.infinity) + _gap;
  }

  @override
  double computeMinIntrinsicWidth(double height) =>
      _m.getMinIntrinsicWidth(double.infinity) + _gap;

  @override
  double computeMinIntrinsicHeight(double width) {
    var t = 0.0;
    if (_hasText) {
      _tp.layout(maxWidth: width);
      t = _tp.height;
    }
    return t + _top + _m.getMinIntrinsicHeight(double.infinity) + _bottom;
  }

  @override
  double computeMaxIntrinsicHeight(double width) =>
      computeMinIntrinsicHeight(width);

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final w = constraints.hasBoundedWidth
        ? constraints.maxWidth
        : computeMaxIntrinsicWidth(double.infinity);
    return constraints.constrain(Size(w, computeMinIntrinsicHeight(w)));
  }

  Offset _mOffset = Offset.zero;

  @override
  void performLayout() {
    final maxW = constraints.hasBoundedWidth
        ? constraints.maxWidth
        : computeMaxIntrinsicWidth(double.infinity);
    _m.layout(BoxConstraints(maxWidth: maxW), parentUsesSize: true);
    final mw = _m.size.width + _gap;
    var th = 0.0;
    var fits = false;
    var lineTop = 0.0;
    var textW = 0.0;
    if (_hasText) {
      _tp.layout(maxWidth: maxW);
      th = _tp.height;
      textW = _tp.width;
      final lines = _tp.computeLineMetrics();
      if (lines.isNotEmpty) {
        final last = lines.last;
        fits = last.left + last.width + mw <= maxW + .01;
        lineTop = th - last.height;
      }
    }
    final width = constraints.hasTightWidth
        ? maxW
        : constraints.constrainWidth(math.max(textW + (fits ? mw : 0), mw));
    final base = fits ? lineTop : th;
    _mOffset = Offset(width - _m.size.width, base + _top);
    size = constraints.constrain(
      Size(width, math.max(th, base + _top + _m.size.height + _bottom)),
    );
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    transform.translateByDouble(_mOffset.dx, _mOffset.dy, 0, 1);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_hasText) _tp.paint(context.canvas, offset - const Offset(0, 1));
    context.paintChild(_m, offset + _mOffset);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      result.addWithPaintOffset(
        offset: _mOffset,
        position: position,
        hitTest: (r, p) => _m.hitTest(r, position: p),
      );

  @override
  void describeSemanticsConfiguration(SemanticsConfiguration config) {
    super.describeSemanticsConfiguration(config);
    if (_hasText) {
      config
        ..label = _span!.toPlainText()
        ..textDirection = TextDirection.ltr;
    }
  }

  @override
  void dispose() {
    _tp.dispose();
    super.dispose();
  }
}

class _VideoThumb extends StatefulWidget {
  const _VideoThumb({required this.path});

  final String path;

  @override
  State<_VideoThumb> createState() => _VideoThumbState();
}

class _VideoThumbState extends State<_VideoThumb> {
  late final VideoPlayerController ctl = VideoPlayerController.file(
    File(widget.path),
  );
  bool ready = false;

  @override
  void initState() {
    super.initState();
    ctl.initialize().then((_) {
      if (mounted) setState(() => ready = true);
    }, onError: (Object _) {});
  }

  @override
  void dispose() {
    ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ready
      ? FittedBox(
          fit: BoxFit.cover,
          clipBehavior: Clip.hardEdge,
          child: SizedBox(
            width: ctl.value.size.width,
            height: ctl.value.size.height,
            child: VideoPlayer(ctl),
          ),
        )
      : const SizedBox.shrink();
}

class _ConfirmedParts extends CustomPainter {
  const _ConfirmedParts(this.fraction, this.color);
  final double fraction;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final bounds = (Offset.zero & size).deflate(1);
    final brush = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = color.withValues(alpha: .25);
    canvas.drawOval(bounds, brush);
    canvas.drawArc(bounds, -math.pi / 2, math.pi * 2 * fraction, false,
        brush..color = color);
  }

  @override
  bool shouldRepaint(_ConfirmedParts oldDelegate) =>
      fraction != oldDelegate.fraction || color != oldDelegate.color;
}
