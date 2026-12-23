import 'package:material_ui/material_ui.dart';

import '../../core/app_state.dart';
import '../../core/messenger_core.dart';
import '../../crypto/contact_card_codec.dart' show RipploError;
import '../../data/app_database.dart';
import '../../translations.dart';
import '../components/privacy_prompt.dart';
import '../components/group_call.dart';
import '../shared_widgets.dart';
import '../ui_request_state.dart';

class CallsView extends StatefulWidget {
  const CallsView({
    super.key,
    required this.state,
    required this.core,
    required this.openChat,
  });
  final RipploState state;
  final Core? core;
  final ValueChanged<String> openChat;

  @override
  State<CallsView> createState() => _CallsViewState();
}

class _CallsViewState extends State<CallsView> {
  String filter = 'callsAll';
  bool dialing = false;
  Db? db;
  Future<List<HistoryRow>>? records;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    bind();
  }

  @override
  void didUpdateWidget(CallsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    bind();
  }

  int generation = 0;
  Future<List<HistoryRow>>? load() {
    final request = ++generation;
    return db?.recentCalls(current: () => mounted && request == generation);
  }

  void bind() {
    final next = ModalRoute.isCurrentOf(context) == false
        ? null
        : widget.core?.dbOrNull;
    if (identical(db, next)) return;
    db?.callRevision.removeListener(refresh);
    db = next;
    db?.callRevision.addListener(refresh);
    records = load();
  }

  void refresh() => setState(() {
    records = load();
  });

  @override
  void dispose() {
    db?.callRevision.removeListener(refresh);
    super.dispose();
  }

  Future<void> redial(String peer) async {
    final core = widget.core;
    final storage = db;
    if (core == null ||
        dialing ||
        storage == null ||
        widget.state.hidesChat(peer)) {
      return;
    }
    bool valid() =>
        mounted &&
        !widget.state.hidesChat(peer) &&
        identical(storage, core.dbOrNull) &&
        ModalRoute.of(context)?.isCurrent != false;
    dialing = true;
    try {
      if (core.needsCallConsent(peer)) {
        if (!await confirmPrivacy(context, 'directNotice') || !valid()) return;
        await core.saveSettings({'directConsent': true});
      }
      if (valid()) await core.startCall(peer);
    } catch (e) {
      if (valid()) {
        toast(t(e is RipploError ? 'err_${e.code}' : 'err_call_unsupported'));
      }
    } finally {
      dialing = false;
    }
  }

  bool matches(Map call) => switch (filter) {
    'callsMissed' => call['reason'] == 'missed',
    'galleryVideo' => call['video'] == true,
    'callsAudio' => call['video'] == false,
    _ => true,
  };

  Widget row(HistoryRow record, Contact peer) {
    final call = record['callRecord'] as Map;
    final missed = call['reason'] == 'missed';
    final time = DateTime.fromMillisecondsSinceEpoch(record['ts'] as int);
    final local = MaterialLocalizations.of(context);
    final date = locale.value == 'ro'
        ? '${time.day.toString().padLeft(2, '0')}.${time.month.toString().padLeft(2, '0')}.${time.year}'
        : local.formatCompactDate(time);
    final clock = local.formatTimeOfDay(
      TimeOfDay.fromDateTime(time),
      alwaysUse24HourFormat:
          MediaQuery.alwaysUse24HourFormatOf(context) || locale.value == 'ro',
    );
    final detail = [
      t(call['dir'] == 'in' ? 'callsIn' : 'callsOut'),
      t(call['video'] == true ? 'galleryVideo' : 'callsAudio'),
      if (call['reason'] != 'ended') t('call_${call['reason']}'),
      if (call['ms'] != 0 || call['reason'] == 'ended')
        fmtDur(call['ms'] as int),
    ].join(' · ');
    return RListRow(
      onTap: () {
        if (!widget.state.hidesChat(peer.id)) widget.openChat(peer.id);
      },
      children: [
        Avatar(name: peer.name, photo: peer.avatar),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              RListName(peer.name, color: missed ? context.rc.danger : null),
              const SizedBox(height: 2),
              Text(
                detail,
                style: rs(
                  context,
                  RipploText.listPrev,
                  missed ? context.rc.danger : context.rc.text2,
                ),
              ),
              Text(
                '$date  ·  $clock',
                style: rs(context, RipploText.listMeta, context.rc.text2),
              ),
            ],
          ),
        ),
        if (widget.core?.canCall(peer) == true)
          RIconBtn(
            icon: LucideIcons.phone,
            label: "${t('callsRedial')} ${peer.name}",
            onTap: () => redial(peer.id),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.state,
    builder: (context, _) => FutureBuilder<List<HistoryRow>>(
      future: records,
      builder: (context, snapshot) {
        final items = <Widget>[];
        if (snapshot.hasError) {
          items.add(REmpty(t('callsError')));
          items.add(RBtn(text: t('callsRetry'), onTap: refresh));
        } else if (snapshot.connectionState == ConnectionState.waiting) {
          items.add(const Center(child: CircularProgressIndicator()));
        } else {
          for (final record in snapshot.data ?? const <HistoryRow>[]) {
            final peer = widget.state.contact(record['chatId'] as String);
            if (peer != null &&
                !widget.state.hidesChat(peer.id) &&
                matches(record['callRecord'] as Map)) {
              items.add(row(record, peer));
            }
          }
          if (items.isEmpty) items.add(REmpty(t('callsEmpty')));
        }
        return RPage(
          lazy: true,
          keepClearOfBars: true,
          children: [
            RHdr(
              children: [
                RHdrTitle(t('callsTab')),
                if (widget.core?.groupCalls.archive != null)
                  RIconBtn(
                    icon: LucideIcons.lock,
                    label: t('gcLibrary'),
                    onTap: () => recordings(context, widget.core!),
                  ),
              ],
            ),
            RSeg<String>(
              options: [
                for (final k in [
                  'callsAll',
                  'callsMissed',
                  'callsAudio',
                  'galleryVideo',
                ])
                  (k, t(k)),
              ],
              value: filter,
              onChanged: (value) => setState(() => filter = value),
            ),
            ...items,
          ],
        );
      },
    ),
  );
}
