part of 'conversation_view.dart';

extension _MessageActions on ChatViewState {
  // A reaction is a durable reply. Collapse changes by original author and
  // sequence, regardless of which relay delivered the update first.
  bool _isReaction(Msg m) => m['reaction'] is int && m.re?['mid'] is String;

  List<Msg> _visibleMessages() {
    _reactions.clear();
    _originals.clear();
    final list = <Msg>[];
    for (final m in msgs) {
      if (!_isReaction(m)) {
        if (!m.unsent && m.from != 'system') _originals[m.id] = m;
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

  bool get _mayPost => !isGroup || chat!.canPost(st.profile?.ripploId);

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

  Map<String, int> _counts(Iterable<Msg> items) {
    final counts = <String, int>{};
    for (final m in items) {
      if (isPaletteEmoji(m.text)) {
        counts.update(m.text!, (n) => n + 1, ifAbsent: () => 1);
      }
    }
    return counts;
  }

  Widget _reactionBar(Msg m, Map<String, Msg> items, RipploColors c) {
    final counts = _counts(items.values);
    final own = items['me'];
    final pending = own != null && own.waiting;
    final visible = counts.keys.take(4).toList();
    // Always keep my reaction visible, even in a busy group.
    if (counts.containsKey(own?.text) && !visible.contains(own?.text)) {
      visible.last = own!.text!;
    }
    final extra = counts.entries
        .where((e) => !visible.contains(e.key))
        .fold(0, (n, e) => n + e.value);
    final out = m.from == 'me';
    final bar = counts.isEmpty && !pending
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(top: 3, bottom: 3),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (counts.isNotEmpty)
                  Flexible(
                    child: Pressable(
                      key: ValueKey('reactions-${m.id}'),
                      radius: 20,
                      label: t('msgReactions'),
                      onTap: () {
                        if (m.unsent || _selected.isNotEmpty || rec) return;
                        _actionMessage = m;
                        _reactionFilter = null;
                        showTool('reactionDetails');
                      },
                      builder: (context, pressed) => Wrap(
                        spacing: 4,
                        runSpacing: 4,
                        alignment: out
                            ? WrapAlignment.end
                            : WrapAlignment.start,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          for (final symbol in visible)
                            _reactionPill(
                              symbol,
                              counts[symbol]!,
                              symbol == own?.text,
                              Object.hashAllUnordered(
                                items.values
                                    .where((v) => v.text == symbol)
                                    .map((v) => v.id),
                              ),
                              pressed,
                              c,
                            ),
                          if (extra > 0)
                            _reactionPill(null, extra, false, 0, pressed, c),
                        ],
                      ),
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
                        padding: const EdgeInsets.all(8),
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
          );
    if (MediaQuery.disableAnimationsOf(context)) return bar;
    return AnimatedSize(
      duration: const Duration(milliseconds: 185),
      curve: Curves.easeOutCubic,
      alignment: out ? Alignment.topRight : Alignment.topLeft,
      child: bar,
    );
  }

  // A new participant can replace another in one frame without changing the count.
  // Stable keys keep unrelated updates and delayed packets from restarting it.
  Widget _reactionPill(
    String? symbol,
    int n,
    bool mine,
    int revision,
    bool pressed,
    RipploColors c,
  ) {
    final ink = mine ? c.actionText : c.text;
    return TweenAnimationBuilder<double>(
      key: ValueKey((symbol, n, mine, revision)),
      tween: Tween(begin: .72, end: 1.0),
      duration: motion(context, const Duration(milliseconds: 320)),
      curve: Curves.easeOutBack,
      builder: (context, size, child) =>
          Transform.scale(scale: size, child: child),
      child: Container(
        constraints: const BoxConstraints(minHeight: 34, minWidth: 39),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: Color.alphaBlend(
            c.accent.withValues(
              alpha: pressed
                  ? .23
                  : mine
                  ? .15
                  : 0,
            ),
            c.surface,
          ),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: mine ? ink.withValues(alpha: .8) : c.divider,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (symbol != null) reactionIcon(symbol, 26),
            if (n > 1 && symbol != null) const SizedBox(width: 4),
            if (n > 1 || symbol == null)
              Text(
                symbol == null ? '+$n' : '$n',
                style: rs(context, RipploText.labelMedium, ink),
              ),
          ],
        ),
      ),
    );
  }

  Widget _reactionOriginal(Msg message, Color tint) {
    final c = context.rc;
    final text = message.text;
    final label = message.att != null
        ? kindLabel(message.att!.kind)
        : ChatPoint.parse(text) != null
        ? t('location')
        : meshPixels(text) != null
        ? t('meshPhoto')
        : snippet(message);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Pressable(
        key: const ValueKey('reaction-original'),
        radius: 16,
        label: t('reactionShowOriginal'),
        onTap: () {
          _closeActions();
          if (!message.unsent) jump(message.id);
        },
        builder: (_, pressed) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          decoration: BoxDecoration(
            color: pressed ? c.surface2 : c.surface,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            children: [
              Container(
                height: 38,
                width: 3,
                decoration: BoxDecoration(
                  color: tint,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: RListName(authorOf(message), color: tint),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          timeLabel(message.ts),
                          style: rs(context, RipploText.sub, c.text2),
                        ),
                      ],
                    ),
                    if (isPaletteEmoji(label))
                      reactionIcon(label, 30)
                    else
                      Text(
                        label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: rs(context, RipploText.bodySmall, c.text2),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Lucide(LucideIcons.chevronRight, color: c.text2, size: 18),
            ],
          ),
        ),
      ),
    );
  }

  Widget _reactionDetails(Msg m) {
    final c = context.rc;
    final items = _reactions[m.id] ?? const <String, Msg>{};
    final counts = _counts(items.values);
    final own = items['me'];
    final hasMine = isPaletteEmoji(own?.text);
    final entries = [
      if (hasMine) own!,
      ...items.values.where((v) => v.from != 'me' && isPaletteEmoji(v.text)),
    ];
    // When the last member in a filtered category leaves, show the full list.
    if (!counts.containsKey(_reactionFilter)) _reactionFilter = null;
    final colors = isGroup
        ? groupAuthorColors([
            ?st.profile?.ripploId,
            ...?chat?.members?.whereType<String>(),
          ], c)
        : const <String, Color>{};

    Widget filter(String? symbol, int count) {
      final selected = symbol == _reactionFilter;
      final ink = selected ? c.actionText : c.text2;
      return Pressable(
        key: ValueKey('filter-${symbol ?? 'all'}'),
        selected: selected,
        radius: 24,
        onTap: () => _editActions(() => _reactionFilter = symbol),
        builder: (_, pressed) => Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(horizontal: 13),
          decoration: BoxDecoration(
            color: selected || pressed
                ? Color.alphaBlend(c.accent.withValues(alpha: .15), c.surface)
                : c.surface,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: selected ? ink : c.divider),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (symbol == null)
                Text(
                  t('reactionAll'),
                  style: rs(context, RipploText.labelLarge, ink),
                )
              else
                reactionIcon(symbol, 26),
              const SizedBox(width: 6),
              Text('$count', style: rs(context, RipploText.labelLarge, ink)),
            ],
          ),
        ),
      );
    }

    Widget member(Msg v) {
      final self = v.from == 'me';
      final canRemove = self && _mayPost;
      final name = authorOf(v);
      return RRow(
        key: ValueKey(v.from),
        onTap: canRemove ? () => fire(_react(m, v.text!)) : null,
        children: [
          Avatar(
            name: self ? st.profile?.name : name,
            photo: self ? st.profile?.avatar : st.contact(v.from)?.avatar,
            size: 38,
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                RListName(
                  name,
                  color: colors[self ? st.profile?.ripploId : v.from],
                ),
                Text(
                  canRemove ? t('reactionRemoveHint') : timeLabel(v.ts),
                  style: rs(context, RipploText.sub, c.text2),
                ),
              ],
            ),
          ),
          reactionIcon(v.text!, 36),
        ],
      );
    }

    return RSheet(
      label: t('msgReactions'),
      onDismiss: _closeActions,
      children: [
        RActionHeader(t('msgReactions'), _closeActions, t('close')),
        _reactionOriginal(
          m,
          colors[m.from == 'me' ? st.profile?.ripploId : m.from] ??
              c.actionText,
        ),
        if (entries.isEmpty)
          RSheetText(t('reactionEmpty'))
        else ...[
          if (counts.length > 1)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    filter(null, entries.length),
                    for (final e in counts.entries) ...[
                      const SizedBox(width: 8),
                      filter(e.key, e.value),
                    ],
                  ],
                ),
              ),
            ),
          RCard(
            children: [
              for (final v in entries)
                if (_reactionFilter == null || v.text == _reactionFilter)
                  member(v),
            ],
          ),
        ],
        if (_mayPost)
          RBtn(
            text: t(hasMine ? 'reactionChange' : 'reactionAdd'),
            icon: hasMine ? LucideIcons.pencil : LucideIcons.plus,
            onTap: () => showTool('reactionPicker'),
          ),
      ],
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
      await copySensitive(list.map((m) => m.text!).join('\n'));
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
              !x.vaultHidden &&
              x.id != id &&
              (x.type == 'group'
                  ? x.canPost(st.profile?.ripploId)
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
    final target = mine ? st.profile?.ripploId ?? '' : m.from;
    final mod =
        widget.live &&
        isGroup &&
        canReply &&
        m.att == null &&
        m.text != null &&
        meshPixels(m.text) == null &&
        !chat!.frozen &&
        chat!.canModerate(st.profile?.ripploId, target);
    final emoji = _reactions[m.id]?['me']?.text;
    final side = mine ? CrossAxisAlignment.end : CrossAxisAlignment.start;
    final align = mine ? Alignment.centerRight : Alignment.centerLeft;
    void finish(VoidCallback run) {
      _closeActions();
      run();
    }

    void change(String op) => finish(
      () => groupDialog(
        context,
        _callCore,
        chat!,
        target,
        authorOf(m),
        msg: m,
        action: op,
      ),
    );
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
                                  selected: symbol == emoji,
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
                                    child: ExcludeSemantics(
                                      child: symbol == '…'
                                          ? Text(
                                              '•••',
                                              style: TextStyle(
                                                fontSize: 13,
                                                color: c.text2,
                                              ),
                                            )
                                          : reactionIcon(symbol, 38),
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
                          if (mod) ...[
                            action(
                              LucideIcons.pencil,
                              'modEdit',
                              () => change('edit'),
                            ),
                            action(
                              LucideIcons.bin,
                              'modHide',
                              () => change('hide'),
                              danger: true,
                            ),
                          ],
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
    if (tool == 'reactionPicker') {
      return EmojiSheet.reactions(
        (symbol) => fire(_react(m, symbol)),
        _closeActions,
        selected: _reactions[m.id]?['me']?.text,
      );
    }
    final groups =
        _reactions[m.id]?.values
            .where((v) => isPaletteEmoji(v.text))
            .toList() ??
        [];
    final info = tool == 'messageInfo';
    final title = t(info ? 'msgInfo' : 'delete');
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
                      reactionIcon(v.text!, 32),
                      Expanded(child: RLabel(authorOf(v))),
                    ],
                  ),
              ],
            ),
        ] else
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
