import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/app_instances.dart' as api;
import '../../core/app_state.dart';
import '../../translations.dart';
import '../shared_widgets.dart';
import '../ui_request_state.dart';

bool historyMatch(Map row, String query, String filter) {
  if (row['reaction'] != null ||
      row['unsent'] == true ||
      row['from'] == 'system' ||
      row['ts'] is! int ||
      row['id'] is! String) {
    return false;
  }
  final a = row['att'];
  final kind = a is! Map
      ? null
      : a['kind'] == 'image'
      ? 'photo'
      : a['kind'] == 'file' && (a['mime'] ?? '').toString().startsWith('video/')
      ? 'video'
      : a['kind'];
  final text = '${row['text'] ?? ''} ${a is Map ? a['name'] ?? '' : ''}'
      .toLowerCase();
  if (filter == 'links' && !RegExp(r'https?://|www\.').hasMatch(text)) {
    return false;
  }
  if (const {'photo', 'video', 'voice', 'file'}.contains(filter) &&
      kind != filter) {
    return false;
  }
  if (query.isEmpty || text.contains(query)) return true;
  if (!RegExp(r'^\d{2}\.\d{2}\.\d{4}$|^\d{4}-\d{2}-\d{2}$').hasMatch(query)) {
    return false;
  }
  final date = DateTime.fromMillisecondsSinceEpoch(row['ts'])
      .toIso8601String()
      .substring(0, 10);
  return date == query || date.split('-').reversed.join('.') == query;
}

class ChatHistorySearch extends StatefulWidget {
  const ChatHistorySearch({
    super.key,
    required this.query,
    required this.filter,
    required this.state,
    required this.open,
  });
  final String query, filter;
  final RipploState state;
  final ValueChanged<String>? open;
  @override
  State<ChatHistorySearch> createState() => _SearchState();
}

class _SearchState extends State<ChatHistorySearch> {
  Timer? timer;
  int revision = 0, limit = 30;
  bool busy = false, failed = false;
  final hits = <({String chat, String id, int ts, String label})>[];
  @override
  void initState() {
    super.initState();
    schedule();
  }

  @override
  void didUpdateWidget(ChatHistorySearch old) {
    super.didUpdateWidget(old);
    if (widget.query != old.query ||
        widget.filter != old.filter ||
        widget.state != old.state) {
      limit = 30;
      schedule();
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    revision++;
    super.dispose();
  }

  void schedule() {
    timer?.cancel();
    hits.clear();
    failed = false;
    final run = ++revision;
    busy =
        widget.query.isNotEmpty ||
        const {
          'links',
          'file',
          'photo',
          'video',
          'voice',
        }.contains(widget.filter);
    if (busy) timer = Timer(const Duration(milliseconds: 320), () => scan(run));
  }

  Future<void> scan(int run) async {
    final db = api.core.dbOrNull;
    final s = widget.state, q = widget.query, f = widget.filter;
    bool valid() =>
        mounted && run == revision && identical(db, api.core.dbOrNull);
    if (db == null || !valid()) return;
    try {
      for (final c in s.chats.toList()) {
        if (!valid()) return;
        bool current() => valid() && !c.vaultHidden && s.chats.contains(c);
        if (!current() ||
            f == 'groups' && c.type != 'group' ||
            f == 'favorites' && c['favorite'] != true ||
            f == 'unread' && c.unread == 0 && c['manualUnread'] != true) {
          continue;
        }
        final cursor = await db.history(c.id, current: current);
        try {
          if (!current()) continue;
          final rows = await cursor.matches(
            (r) => historyMatch(r, q, f),
            limit + 1,
            current: current,
          );
          if (!current()) continue;
          for (final row in rows) {
            final a = row['att'];
            final text = '${row['text'] ?? ''}'.trim();
            final label = text.isNotEmpty
                ? text
                : a is Map
                ? '${a['name'] ?? a['kind'] ?? ''}'
                : '';
            hits.add((
              chat: c.id,
              id: row['id'] as String,
              ts: row['ts'] as int,
              label: label.length > 150 ? '${label.substring(0, 150)}…' : label,
            ));
          }
          hits.sort((a, b) => b.ts.compareTo(a.ts));
          if (hits.length > limit + 1) hits.length = limit + 1;
        } finally {
          cursor.close();
        }
      }
    } catch (_) {
      if (valid()) failed = true;
    } finally {
      if (valid()) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    final ro = locale.value == 'ro';
    final visible = {
      for (final c in s.chats)
        if (!c.vaultHidden) c.id: c,
    };
    return Column(
      children: [
        if (busy) const LinearProgressIndicator(),
        if (failed) RHint(t('historyFailed')),
        if (!busy && widget.query.isEmpty && hits.isEmpty)
          RHint(
            ro
                ? 'Caută în mesaje sau scrie o dată (ZZ.LL.AAAA).'
                : 'Search messages or type a date (DD.MM.YYYY).',
          ),
        if (!busy && hits.isNotEmpty) RSection(ro ? 'Mesaje' : 'Messages'),
        if (!busy)
          for (final h in hits.take(limit))
            if (visible[h.chat] case final c?)
              RListRow(
                onTap: () {
                  if (s.hidesChat(c.id) || !s.chats.contains(c)) return;
                  ui.searchTarget = (chat: c.id, message: h.id);
                  widget.open?.call(c.id);
                },
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        RListName(c.name),
                        RListPrev(
                          children: [
                            Text(
                              s.settings['hidePreviews'] == true
                                  ? DateTime.fromMillisecondsSinceEpoch(h.ts)
                                        .toString()
                                        .substring(0, 16)
                                  : h.label,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
        if (!busy && hits.length > limit)
          RBtn(
            text: ro ? 'Mai multe rezultate' : 'More results',
            onTap: () => setState(() {
              limit += 30;
              schedule();
            }),
          ),
      ],
    );
  }
}
