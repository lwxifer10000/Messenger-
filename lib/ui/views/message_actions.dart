part of 'conversation_view.dart';

extension _MessageActions on ChatViewState {
  // A reaction is a durable reply. Collapse changes by original author and
  // sequence, regardless of which relay delivered the update first.
  bool _isReaction(Msg m) => m['reaction'] is int && m.re?['mid'] is String;

  List<Msg> _visibleMessages() {
    _reactions.clear();
    final list = <Msg>[];
    for (final m in msgs) {
      if (!_isReaction(m)) {
        list.add(m);
        continue;
      }
      final target = m.re!['mid'] as String;
      final seq = m['reaction'] as int;
      final group = _reactions.putIfAbsent(target, () => {});
      final old = group[m.from]?['reaction'];
      if (old is! int || old < seq) group[m.from] = m;
    }
    return list;
  }

  Msg? get _pin {
    final mid = chat?['pinnedMessage'];
    return mid == null
        ? null
        : msgs.where((m) => m.id == mid && !m.unsent).firstOrNull;
  }

  bool get _mayPost =>
      !isGroup ||
      chat?['announcements'] != true ||
      chat?['owner'] == st.profile?.ripploId;

  void _showActions(Msg m) {
    if (!mounted || m.unsent || _selected.isNotEmpty || rec || viewer != null) {
      return;
    }
    _actionMessage = m;
    showTool('message');
  }

  void _closeActions() {
    _actionMessage = null;
    showTool(null);
  }

  void _changePin(Msg m) async {
    final owner = chat;
    if (owner == null || m.unsent) return;
    final old = owner['pinnedMessage'];
    owner.put('pinnedMessage', old == m.id ? null : m.id);
    try {
      if (widget.live) await api.core.persistChat(owner);
    } catch (_) {
      owner.put('pinnedMessage', old);
      toast(t('msgActionError'));
    }
  }

  Widget _pinnedBar(Msg m) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Pressable(
      onTap: () => jump(m.id),
      builder: (context, pressed) {
        final c = context.rc;
        return Container(
          padding: const EdgeInsets.only(left: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            color: pressed ? c.surface2 : c.surface,
          ),
          child: Row(
            children: [
              Lucide(LucideIcons.pushPin, color: c.actionText, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      t('msgPinned'),
                      style: rs(context, RipploText.btnSm, c.actionText),
                    ),
                    Text(
                      snippet(m),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: rs(context, RipploText.rowHint),
                    ),
                  ],
                ),
              ),
              RIconBtn(
                icon: LucideIcons.x,
                label: t('msgUnpin'),
                onTap: () => _changePin(m),
              ),
            ],
          ),
        );
      },
    ),
  );

  Widget _reactionBar(Msg m, Map<String, Msg> items, RipploColors c) {
    final counts = <String, int>{};
    for (final entry in items.values) {
      if (entry.text != null && entry.text != clearReaction) {
        counts.update(entry.text!, (n) => n + 1, ifAbsent: () => 1);
      }
    }
    final own = items['me'];
    final pending = own != null && own.waiting;
    if (counts.isEmpty && !pending) return const SizedBox.shrink();
    return GestureDetector(
      onTap: () => _showActions(m),
      child: Container(
        margin: const EdgeInsets.only(top: 2, bottom: 3),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: c.surface,
          border: Border.all(
            color: counts.containsKey(items['me']?.text)
                ? c.actionText
                : c.divider,
          ),
          borderRadius: BorderRadius.circular(15),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (counts.isNotEmpty)
              Flexible(
                child: Text(
                  counts.entries
                      .map((e) => e.value == 1 ? e.key : '${e.key} ${e.value}')
                      .join('  '),
                  style: rs(context, RipploText.rowHint),
                ),
              ),
            if (pending) ...[
              if (counts.isNotEmpty) const SizedBox(width: 6),
              if (own.awaitingRelay)
                Semantics(
                  label: statusLabel(own),
                  child: Lucide(
                    LucideIcons.historyClock,
                    size: 16,
                    color: c.text2,
                  ),
                )
              else
                Pressable(
                  label: '${statusLabel(own)} · ${t('retry')}',
                  onTap: () {
                    if (widget.live) fire(api.retry(own.id));
                  },
                  builder: (context, pressed) => Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 6,
                      horizontal: 4,
                    ),
                    child: Lucide(
                      LucideIcons.refreshCw,
                      size: 18,
                      color: c.actionText,
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _react(Msg m, String value) async {
    final symbol = _reactions[m.id]?['me']?.text == value
        ? clearReaction
        : value;
    _closeActions();
    if (m.unsent || !_mayPost) return;
    try {
      if (widget.live) await api.core.react(id, m.id, symbol);
    } catch (_) {
      toast(t('msgActionError'));
    }
  }

  bool _canCopy(Msg m) => (m.text ?? '').isNotEmpty;
  bool _canForward(Msg m) {
    final att = m.att;
    return att == null
        ? _canCopy(m)
        : att.size <= api.maxFile &&
              (att.bytes != null || att.attId != null) &&
              !m.attachmentMissing &&
              m['xftp'] == null;
  }

  void _copyMessages(List<Msg> list) async {
    try {
      await Clipboard.setData(
        ClipboardData(text: list.map((m) => m.text!).join('\n')),
      );
      toast(t('msgCopied'));
    } catch (_) {
      toast(t('msgActionError'));
    }
  }

  Future<void> _forwardMessages(List<Msg> list, Chat target) async {
    if (!widget.live || !mounted) return;
    final core = api.core;
    try {
      for (final m in list) {
        if (!mounted ||
            core != api.core ||
            m.unsent ||
            !msgs.contains(m) ||
            !st.chats.contains(target)) {
          return;
        }
        final att = m.att;
        if (att == null) {
          await core.sendText(target.id, m.text);
        } else {
          final data = await core.readMedia(att);
          if (data == null || !mounted || core != api.core || m.unsent) {
            throw RipploError('no_message');
          }
          await core.sendAttachment(
            target.id,
            (bytes: data, type: att.mime, duration: att.duration),
            att.kind,
            name: att['name'] as String?,
            duration: att.duration,
            wave: att.wave,
            caption: m.text,
          );
        }
      }
      toast(t('msgForwarded'));
    } catch (e) {
      toast(
        t(
          e is RipploError && e.code == 'media_locked'
              ? 'err_media_locked'
              : 'msgActionError',
        ),
      );
    }
  }

  void _confirmDelete(List<Msg> list) {
    _closeActions();
    ui.confirm = ConfirmRequest(
      title: t('msgLocalDelete'),
      text: t('msgDeleteHint'),
      ok: t('delete'),
      danger: true,
      onOk: () async {
        if (!mounted || !widget.live) return;
        final core = api.core;
        try {
          for (final m in list) {
            if (!mounted || core != api.core || m.unsent || !msgs.contains(m)) {
              continue;
            }
            if (playing == m.id) await stopAudio();
            if (replyTo?.id == m.id) replyTo = null;
            await core.removeMessage(id, m.id);
          }
          if (mounted) _editActions(_selected.clear);
        } catch (_) {
          toast(t('msgActionError'));
        }
      },
    );
  }

  List<Msg> get _batch =>
      msgs.where((m) => _selected.contains(m.id) && !m.unsent).toList();

  Widget _selectionBar() {
    final list = _batch;
    return SafeArea(
      bottom: false,
      child: Row(
        children: [
          RIconBtn(
            icon: LucideIcons.x,
            label: t('cancel'),
            onTap: () => _editActions(_selected.clear),
          ),
          Expanded(child: RLabel(t('msgCount', {'n': list.length}))),
          if (list.every(_canCopy))
            RIconBtn(
              icon: LucideIcons.copy,
              label: t('copyPoint'),
              onTap: () {
                _copyMessages(list);
                _editActions(_selected.clear);
              },
            ),
          if (list.every(_canForward))
            RIconBtn(
              icon: LucideIcons.forward,
              label: t('msgForward'),
              onTap: () => showTool('forward'),
            ),
          RIconBtn(
            icon: LucideIcons.bin,
            label: t('msgLocalDelete'),
            onTap: () => _confirmDelete(list),
          ),
        ],
      ),
    );
  }

  Widget _selectionRow(Msg m, Widget row, RipploColors c) {
    final checked = _selected.contains(m.id);
    return Pressable(
      selected: checked,
      label: snippet(m),
      onTap: () => _editActions(() {
        if (!_selected.remove(m.id)) _selected.add(m.id);
      }),
      builder: (context, pressed) => Container(
        constraints: const BoxConstraints(minHeight: 48),
        color: checked || pressed ? c.accent.withValues(alpha: .12) : null,
        child: Row(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: checked
                  ? Lucide(LucideIcons.selected, color: c.actionText, size: 22)
                  : Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: c.text2),
                      ),
                    ),
            ),
            Expanded(child: IgnorePointer(child: row)),
          ],
        ),
      ),
    );
  }

  Widget _forwardSheet() {
    final list = _selected.isNotEmpty ? _batch : [?_actionMessage];
    final targets = st.chats
        .where(
          (x) =>
              x.id != id &&
              (x.type == 'group'
                  ? (x['announcements'] != true ||
                        x['owner'] == st.profile?.ripploId)
                  : (st.contact(x.id) != null &&
                        st.contact(x.id)?.request == null &&
                        st.contact(x.id)?.conflict == false)),
        )
        .toList();
    return RSheet(
      label: t('msgForward'),
      onDismiss: _closeActions,
      children: [
        RActionHeader(t('msgForward'), _closeActions, t('cancel')),
        if (targets.isEmpty) RSheetText(t('msgNoTarget')),
        if (targets.isNotEmpty)
          RCard(
            children: [
              for (final target in targets)
                REntry(
                  target.type == 'group'
                      ? LucideIcons.users
                      : LucideIcons.messageCircle,
                  target.name,
                  opens: true,
                  onTap: () {
                    _closeActions();
                    ui.confirm = ConfirmRequest(
                      title: t('msgForward'),
                      text: t('msgSendTo', {'name': target.name}),
                      ok: t('msgForward'),
                      onOk: () async {
                        if (mounted) _editActions(_selected.clear);
                        await _forwardMessages(list, target);
                      },
                    );
                  },
                ),
            ],
          ),
      ],
    );
  }

  Widget _actionOverlay() {
    final m = _actionMessage!;
    final mine = m.from == 'me';
    final c = context.rc;
    final pinned = chat?['pinnedMessage'] == m.id;
    final canReply = _mayPost && m['reaction'] == null;
    final emoji = _reactions[m.id]?['me']?.text;
    final side = mine ? CrossAxisAlignment.end : CrossAxisAlignment.start;
    final align = mine ? Alignment.centerRight : Alignment.centerLeft;
    void finish(VoidCallback run) {
      _closeActions();
      run();
    }

    Widget action(
      LucideData icon,
      String label,
      VoidCallback run, {
      bool danger = false,
    }) => Pressable(
      label: t(label),
      onTap: run,
      builder: (ctx, pressed) => Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
        color: pressed ? c.surface2 : null,
        child: Row(
          children: [
            Lucide(icon, size: 22, color: danger ? c.danger : c.text),
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                t(label),
                style: rs(context, RipploText.body, danger ? c.danger : c.text),
              ),
            ),
          ],
        ),
      ),
    );
    BoxDecoration panel(double radius) => BoxDecoration(
      color: c.surface,
      border: Border.all(color: c.text.withValues(alpha: .075), width: .6),
      boxShadow: [
        BoxShadow(
          color: const Color(0x29000000),
          blurRadius: 18,
          offset: const Offset(0, 5),
        ),
      ],
      borderRadius: BorderRadius.circular(radius),
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        ModalBarrier(
          color: c.light ? const Color(0x76000000) : const Color(0xb5101116),
          dismissible: true,
          onDismiss: _closeActions,
          semanticsLabel: t('close'),
        ),
        SafeArea(
          child: LayoutBuilder(
            builder: (context, bounds) => Align(
              alignment: align,
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: side,
                  children: [
                    if (canReply) ...[
                      Container(
                        constraints: const BoxConstraints(maxWidth: 356),
                        decoration: panel(32),
                        padding: const EdgeInsets.all(4),
                        child: Row(
                          children: [
                            for (final symbol in [...quickReactions, '…'])
                              Expanded(
                                child: Pressable(
                                  label: symbol == '…'
                                      ? t('msgReactions')
                                      : symbol,
                                  onTap: () => symbol == '…'
                                      ? showTool('reactionPicker')
                                      : fire(_react(m, symbol)),
                                  builder: (ctx, pressed) => Container(
                                    height: 48,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: symbol == emoji
                                          ? c.action.withValues(alpha: .35)
                                          : pressed || symbol == '…'
                                          ? c.surface2
                                          : null,
                                    ),
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text(
                                        symbol,
                                        style: rs(
                                          context,
                                          const TextStyle(
                                            fontFamilyFallback: [
                                              'Noto Color Emoji',
                                            ],
                                            fontSize: 26,
                                            height: 1.2,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                    GestureDetector(
                      onTap: _closeActions,
                      child: Container(
                        constraints: BoxConstraints(
                          maxWidth: bounds.maxWidth * .85,
                        ),
                        decoration: BoxDecoration(
                          color: mine ? c.action : c.surface2,
                          borderRadius: BorderRadius.only(
                            topLeft: const Radius.circular(18),
                            topRight: const Radius.circular(18),
                            bottomLeft: Radius.circular(mine ? 18 : 5),
                            bottomRight: Radius.circular(mine ? 5 : 18),
                          ),
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 13,
                          vertical: 9,
                        ),
                        child: m.att == null && isChatEmoji(m.text)
                            ? IgnorePointer(child: AnimatedSymbol(m.text!))
                            : Text(
                                snippet(m),
                                maxLines: 4,
                                overflow: TextOverflow.ellipsis,
                                style: rs(
                                  context,
                                  RipploText.chatBody,
                                  mine ? c.onAction : c.text,
                                ),
                              ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      width: math.min(232, bounds.maxWidth - 28),
                      decoration: panel(21),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (canReply)
                            action(
                              LucideIcons.reply,
                              'msgReply',
                              () => finish(() {
                                replyToMessage(m);
                                focus.requestFocus();
                              }),
                            ),
                          if (_canForward(m))
                            action(
                              LucideIcons.forward,
                              'msgForward',
                              () => showTool('forward'),
                            ),
                          if (_canCopy(m))
                            action(
                              LucideIcons.copy,
                              'copyPoint',
                              () => finish(() => _copyMessages([m])),
                            ),
                          action(
                            LucideIcons.selected,
                            'msgSelect',
                            () => finish(
                              () => _editActions(() => _selected.add(m.id)),
                            ),
                          ),
                          action(
                            LucideIcons.info,
                            'msgInfo',
                            () => showTool('messageInfo'),
                          ),
                          action(
                            LucideIcons.pushPin,
                            pinned ? 'msgUnpin' : 'msgPin',
                            () => finish(() => _changePin(m)),
                          ),
                          action(
                            LucideIcons.bin,
                            'delete',
                            () => showTool('deleteMessage'),
                            danger: true,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _detailSheet() {
    final m = _actionMessage!;
    final groups =
        _reactions[m.id]?.values
            .where((v) => v.text != clearReaction)
            .toList() ??
        [];
    final info = tool == 'messageInfo';
    final title = t(
      info
          ? 'msgInfo'
          : tool == 'reactionPicker'
          ? 'msgReactions'
          : 'delete',
    );
    return RSheet(
      label: title,
      onDismiss: _closeActions,
      children: [
        RActionHeader(title, _closeActions, t('close')),
        if (info) ...[
          RCard(
            children: [
              REntry(
                LucideIcons.messageCircle,
                authorOf(m),
                subtitle: RHint('${dayLabel(m.ts)} · ${timeLabel(m.ts)}'),
              ),
              REntry(
                LucideIcons.info,
                m.from == 'me' ? statusLabel(m) : t('msgReceived'),
              ),
              if (m.att != null)
                REntry(
                  fileIcon,
                  kindLabel(m.att!.kind),
                  subtitle: RHint('${m.att!.size} B'),
                ),
            ],
          ),
          if (groups.isNotEmpty)
            RCard(
              children: [
                for (final v in groups)
                  RRow(
                    children: [
                      Text(v.text!),
                      Expanded(child: RLabel(authorOf(v))),
                    ],
                  ),
              ],
            ),
        ] else if (tool == 'reactionPicker')
          Wrap(
            alignment: WrapAlignment.center,
            children: [
              for (final symbol in {
                ...quickReactions,
                ...emojiSets.expand((row) => row),
              }..remove(clearReaction))
                Pressable(
                  label: symbol,
                  onTap: () => fire(_react(m, symbol)),
                  builder: (_, pressed) => Container(
                    color: pressed ? context.rc.surface2 : null,
                    width: 48,
                    height: 48,
                    alignment: Alignment.center,
                    child: Text(
                      symbol,
                      style: rs(
                        context,
                        const TextStyle(
                          fontSize: 26,
                          fontFamilyFallback: ['Noto Color Emoji'],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          )
        else
          RCard(
            children: [
              REntry(
                LucideIcons.bin,
                t('msgLocalDelete'),
                onTap: () => _confirmDelete([m]),
              ),
              if (m.from == 'me' && !m.externalCopy)
                REntry(
                  LucideIcons.cloudOff,
                  t('unsend'),
                  color: context.rc.danger,
                  onTap: () {
                    _closeActions();
                    confirmUnsend(m);
                  },
                ),
            ],
          ),
      ],
    );
  }
}
