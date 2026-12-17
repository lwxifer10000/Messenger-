import 'dart:async';
import 'package:material_ui/material_ui.dart';
import '../../services/native_sms.dart';
import '../../translations.dart';
import '../shared_widgets.dart';
import '../components/carrier_controls.dart';
import '../components/sim_tools.dart';
import '../components/message_receipt.dart';
import 'chat_list_view.dart';
import 'mms_view.dart';

typedef _Review = ({String number, String text, int sub, int parts});

class SmsView extends StatefulWidget {
  const SmsView({super.key, required this.onBack, this.service});
  final VoidCallback onBack;
  final NativeSms? service;

  @override
  State<SmsView> createState() => _SmsViewState();
}

class _SmsViewState extends State<SmsView> with WidgetsBindingObserver {
  late final api = widget.service ?? nativeSms;
  final address = TextEditingController(), body = TextEditingController();
  final search = TextEditingController();
  Timer? debounce;
  String folder = 'inbox', draftId = '', rule = '';
  List<SavedSms> drafts = [];
  static const labels = {
    'inbox': 'smsInbox',
    'drafts': 'smsDrafts',
    'archive': 'smsArchive',
    'spam': 'smsSpam',
    'blocked': 'smsBlocked',
  };
  final scroll = ScrollController();
  SmsAccess? access;
  List<SmsRow> rows = [], pins = [];
  Map<String, SmsPerson> people = {};
  bool muted = false;
  int? thread, selected;
  int generation = 0;
  bool busy = false, older = false, settings = false, discard = false;
  String? issue;
  _Review? review;
  bool requestReport = false, mmsOpen = false;
  SmsDraft? request;
  bool get inbox => thread == null;
  bool fromChats = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    api.addListener(changed);
    final direct = api.takeThread();
    if (direct != null) {
      fromChats = true;
      thread = direct.thread;
      address.text = direct.address;
      rule = direct.rule;
      muted = direct.muted;
    }
    changed();
  }

  @override
  void dispose() {
    generation++;
    api.removeListener(changed);
    WidgetsBinding.instance.removeObserver(this);
    unawaited(api.observe(this, false));
    debounce?.cancel();
    search.dispose();
    address.dispose();
    body.dispose();
    scroll.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) changed();
  }

  void changed() {
    final d = api.take();
    if (d != null) {
      if (mmsOpen || busy || review != null || body.text.isNotEmpty) {
        setState(() => issue = 'smsBusy');
      } else {
        request = d;
      }
    }
    unawaited(refresh());
  }

  Future<void> refresh({bool more = false}) async {
    final stamp = ++generation;
    try {
      final status = await api.status();
      if (!mounted || generation != stamp) return;
      if (!status.ready) {
        unawaited(api.observe(this, false));
        setState(() {
          reset();
          folder = 'inbox';
          drafts = [];
          search.clear();
          debounce?.cancel();
          access = status;
          rows = [];
          selected = null;
        });
        return;
      }
      unawaited(api.observe(this, true));
      final d = request;
      request = null;
      setState(() {
        access = status;
        if (!status.contacts) people = {};
        if (!status.sims.containsKey(selected)) {
          review = null;
          selected = draftId.isEmpty ? status.preferred : null;
        }
        if (d != null) {
          reset();
          folder = 'inbox';
          search.clear();
          if (d.invalid) {
            issue = 'smsInvalid';
          } else if (!d.inbox) {
            thread = 0;
            address.text = d.address;
            body.text = d.body;
          }
        }
      });
      if (thread == 0) {
        if (status.contacts) await resolvePeople(stamp, [address.text]);
        return;
      }
      if (inbox && folder == 'drafts') {
        try {
          final saved = await api.drafts(search.text);
          if (!mounted || generation != stamp) return;
          setState(() => drafts = saved);
          if (status.contacts) {
            await resolvePeople(stamp, saved.map((v) => v.address));
          }
        } catch (_) {
          if (!mounted || generation != stamp) return;
          setState(() {
            drafts = [];
            issue = 'smsDraftError';
          });
        }
        return;
      }
      final before = more && rows.isNotEmpty ? rows.last.id : 0;
      final fixed = before > 0
          ? pins
          : (inbox && folder == 'inbox' && status.pins.isNotEmpty
                ? await api.pinned(search.text)
                : <SmsRow>[]);
      if (!mounted || generation != stamp) return;
      final page = await api.list(
        thread ?? 0,
        before: before,
        folder: folder,
        query: search.text,
      );
      if (!mounted || generation != stamp) return;
      setState(() {
        rows = before > 0 ? [...rows, ...page] : page;
        pins = fixed;
        if (!inbox && rows.isNotEmpty) muted = rows.first.muted;
        older = page.length == NativeSms.page;
      });
      if (status.contacts) {
        await resolvePeople(
          stamp,
          inbox ? [...fixed, ...page].map((r) => r.address) : [address.text],
          append: before > 0,
        );
      }
    } catch (_) {
      if (!mounted || generation != stamp) return;
      setState(() {
        rows = [];
        review = null;
        drafts = [];
        people = {};
        pins = [];
        access = null;
        issue = 'smsErr';
      });
    }
  }

  Future<void> resolvePeople(
    int stamp,
    Iterable<String> numbers, {
    bool append = false,
  }) async {
    final found = await api.people(numbers);
    if (!mounted || stamp != generation || access?.contacts != true) return;
    setState(() {
      people = append ? {...people, ...found} : found;
    });
  }

  void reset() {
    mmsOpen = false;
    people = {};
    pins = [];
    muted = false;
    draftId = rule = '';
    thread = null;
    rows = [];
    older = settings = discard = false;
    issue = null;
    review = null;
    address.clear();
    body.clear();
  }

  void open([SmsRow? row]) {
    setState(() {
      reset();
      thread = row?.thread ?? 0;
      address.text = row?.address ?? '';
      rule = row?.rule ?? '';
      muted = row?.muted ?? false;
      if (row == null) search.clear();
    });
    unawaited(refresh());
  }

  void back() {
    if (busy) return;
    if (review != null || settings || discard) {
      setState(() {
        review = null;
        settings = discard = false;
      });
    } else if (!inbox) {
      if (body.text.isNotEmpty || draftId.isNotEmpty) {
        setState(() => discard = true);
      } else {
        closeThread();
      }
    } else if (search.text.isNotEmpty || folder != 'inbox') {
      switchFolder(search.text.isEmpty ? 'inbox' : folder);
    } else {
      widget.onBack();
    }
  }

  void closeThread() {
    if (fromChats) {
      widget.onBack();
      return;
    }
    setState(reset);
    unawaited(refresh());
  }

  Future<void> action(
    Future<void> Function() task, [
    String error = 'smsErr',
  ]) async {
    if (busy) return;
    setState(() {
      busy = true;
      issue = null;
    });
    try {
      await task();
    } catch (_) {
      if (mounted) {
        setState(() {
          issue = error;
          review = null;
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> ask(String key) => action(() async {
    await api.request(key);
    if (mounted) await refresh();
  });

  Future<void> pick() => action(() async {
    final value = await SimTools.channel.invokeMethod<String>('pickPhone');
    if (mounted && value != null) {
      setState(() => address.text = normalizePhone(value) ?? '');
      await refresh();
    }
  }, 'simPickError');

  Future<void> prepare() => action(() async {
    final n = normalizePhone(address.text), text = body.text, sim = selected;
    if (n == null) {
      issue = 'invalidNumber';
      return;
    }
    if (sim == null) {
      issue = 'smsNoSim';
      return;
    }
    if (text.trim().isEmpty || text.length > 1000) {
      issue = 'smsInvalid';
      return;
    }
    FocusScope.of(context).unfocus();
    final count = await api.segments(sim, text);
    if (!mounted || selected != sim || access?.ready != true || count < 1) {
      return;
    }
    setState(() {
      requestReport = false;
      review = (number: n, text: text, sub: sim, parts: count);
    });
  }, 'smsErrorSend');

  Future<void> send(_Review r) => action(() async {
    if (review != r || r.sub != selected || access?.ready != true) return;
    final savedId = draftId;
    final id = await api.send(
      r.sub,
      r.number,
      r.text,
      r.parts,
      report: requestReport,
    );
    var retained = false;
    if (savedId.isNotEmpty) {
      // Dispatch has already happened. A cleanup error must never invite a retry.
      try {
        await api.deleteDraft(savedId);
      } catch (_) {
        retained = true;
      }
    }
    if (!mounted) return;
    setState(() {
      if (thread == 0) folder = 'inbox';
      reset();
      search.clear();
      if (retained) issue = 'smsDraftRetained';
      if (id > 0) {
        thread = id;
        address.text = r.number;
      }
    });
    if (scroll.hasClients) scroll.jumpTo(0);
    await refresh();
  }, 'smsErrorSend');

  String simName(int id) {
    final slot = access?.sims[id] ?? 0;
    return slot > 0 ? 'SIM $slot' : t('smsDefaultSim');
  }

  Widget icon(LucideData data, String label, VoidCallback tap) =>
      RIconBtn(icon: data, label: t(label), onTap: busy ? null : tap);

  Widget portrait(String number, bool unread) {
    final c = context.rc;
    final photo = people[number]?.photo;
    final fallback = RIconFrame(
      people.containsKey(number)
          ? LucideIcons.users
          : LucideIcons.messageCircle,
      color: unread ? c.accent : c.text2,
    );
    if (photo == null || photo.isEmpty) return fallback;
    return ClipOval(
      child: Image.memory(
        photo,
        width: 40,
        height: 40,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => fallback,
      ),
    );
  }

  Future<void> toggleContacts() => action(() async {
    final enable = access?.contacts != true;
    if (!enable) setState(() => people = {});
    await api.request(enable ? 'contactsOn' : 'contactsOff');
    if (!mounted) return;
    await refresh();
    if (mounted && enable && access?.contacts != true) {
      setState(() => issue = 'smsContactsDenied');
    }
  }, 'smsContactsDenied');

  Widget external(LucideData icon, String label, VoidCallback open) => REntry(
    icon,
    t(label),
    trailing: Lucide(
      LucideIcons.externalLink,
      size: 18,
      color: context.rc.text2,
    ),
    onTap: busy ? null : open,
  );

  Widget ruleRow(LucideData icon, String op, String label, {Color? color}) =>
      REntry(
        icon,
        t(label),
        color: color,
        onTap: busy ? null : () => organize(op),
      );

  List<Widget> threadOptions(SmsAccess status) {
    final number = address.text;
    final person = people[number];
    final pinned = status.pins.contains(thread);
    final sender = number.trim().isNotEmpty;
    final alerts = sender && folder != 'blocked' && folder != 'spam';
    final c = context.rc;
    return [
      RSection(t('smsThreadSection')),
      RCard(
        children: [
          RRow(
            children: [
              portrait(number, false),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    RLabel(
                      person?.name ??
                          (number.isEmpty ? t('smsUnknown') : number),
                    ),
                    RHint(person == null ? t('smsCarrier') : number),
                  ],
                ),
              ),
            ],
          ),
          if (normalizePhone(number) != null)
            external(
              LucideIcons.users,
              person != null ? 'smsOpenContact' : 'smsAddContact',
              () => action(() => api.contactEditor(number), 'smsEditorError'),
            ),
          if (folder == 'inbox')
            ruleRow(
              LucideIcons.pushPin,
              pinned ? 'unpin' : 'pin',
              pinned ? 'smsUnpin' : 'smsPin',
            ),
          if (alerts) ...[
            ruleRow(
              muted ? LucideIcons.bell : LucideIcons.quietMoon,
              muted ? 'unmute' : 'mute',
              muted ? 'smsUnmute' : 'smsMute',
            ),
            if (status.channels)
              external(
                LucideIcons.channelSliders,
                'smsTone',
                () => action(() => api.channelSettings(number), 'smsToneError'),
              ),
          ],
        ],
      ),
      if (alerts) RHint(t('smsToneHint')),
      if (body.text.isEmpty &&
          (sender || folder == 'archive' || folder == 'inbox')) ...[
        RSection(t('smsRulesSection')),
        RCard(
          children: [
            if (folder == 'archive')
              ruleRow(LucideIcons.archiveBox, 'restore', 'smsRestore')
            else if (folder == 'inbox')
              ruleRow(LucideIcons.archiveBox, 'archive', 'archiveChat'),
            if (sender) ...[
              if (folder == 'blocked')
                ruleRow(LucideIcons.check, 'clear', 'smsUnblock')
              else
                ruleRow(
                  LucideIcons.blocked,
                  'blocked',
                  'smsBlock',
                  color: c.danger,
                ),
              if (folder == 'spam')
                ruleRow(LucideIcons.shieldCheck, 'allow', 'smsNotSpam')
              else if (folder != 'blocked')
                ruleRow(LucideIcons.shieldAlert, 'spam', 'smsMarkSpam'),
              if (rule == 'allow')
                ruleRow(LucideIcons.shieldQuestion, 'clear', 'smsRemoveTrust'),
            ],
          ],
        ),
        RHint(t('smsRulesHint')),
      ],
    ];
  }

  Widget defaults() =>
      external(LucideIcons.settings, 'smsSettings', () => ask('settings'));

  Widget setup(SmsAccess? status) {
    final c = context.rc;
    return ListView(
      padding: EdgeInsets.only(
        top: 10,
        bottom: 24 + MediaQuery.paddingOf(context).bottom,
      ),
      children: gapped(
        [
          if (status == null || !status.ready) ...[
            RCard(
              children: [
                REntry(
                  LucideIcons.messageCircle,
                  t('smsSetup'),
                  subtitle: RHint(t('smsPurpose')),
                ),
              ],
            ),
            RHint(t('smsPrivacy')),
            RCard(
              pad: true,
              children: [
                RHint(t('smsCaution'), color: c.warn),
                const SizedBox(height: 8),
                RHint(t('smsMms'), color: c.warn),
              ],
            ),
            if (status != null && !status.available)
              RHint(t('smsUnavailable'))
            else if (status != null && !status.role)
              RBtn(text: t('smsRole'), onTap: busy ? null : () => ask('role'))
            else if (status != null)
              RBtn(
                text: t('smsPermissions'),
                onTap: busy ? null : () => ask('permissions'),
              ),
            RCard(children: [defaults()]),
          ] else ...[
            if (thread != null && thread! > 0) ...threadOptions(status),
            RSection(t('smsGeneralSection')),
            RCard(
              children: [
                REntry(
                  LucideIcons.shieldCheck,
                  t('smsFilter'),
                  trailing: RSwitch(
                    label: t('smsFilter'),
                    value: status.filter,
                    onChanged: busy
                        ? null
                        : (value) => organize(value ? 'filterOn' : 'filterOff'),
                  ),
                ),
                RRow(children: [Expanded(child: RHint(t('smsFilterHint')))]),
              ],
            ),
            RCard(
              children: [
                REntry(
                  LucideIcons.users,
                  t('smsContacts'),
                  subtitle: RHint(t('smsContactsHint')),
                ),
                RRow(
                  onTap: busy ? null : toggleContacts,
                  children: [
                    Expanded(
                      child: RLabel(
                        t(status.contacts ? 'smsContactsOff' : 'smsContactsOn'),
                        color: c.accent,
                      ),
                    ),
                    Lucide(
                      status.contacts ? LucideIcons.x : LucideIcons.plus,
                      size: 18,
                      color: c.accent,
                    ),
                  ],
                ),
              ],
            ),
            RCard(
              children: [
                if (!status.phone)
                  REntry(
                    LucideIcons.simCard,
                    t('smsSimPermission'),
                    subtitle: RHint(t('smsSimHint')),
                    onTap: busy ? null : () => ask('phone'),
                  ),
                defaults(),
              ],
            ),
            RSection(t('smsInfoSection')),
            RCard(
              pad: true,
              children: gapped(
                [
                  RHint(t('smsReplyHint')),
                  RHint(t('smsStatusHint')),
                  RHint(t('smsMms'), color: c.warn),
                ],
                10,
                vertical: true,
              ),
            ),
          ],
        ],
        12,
        vertical: true,
      ),
    );
  }

  Widget moreButton() => RBtn(
    text: t('smsOlder'),
    kind: RBtnKind.ghost,
    sm: true,
    onTap: busy ? null : () => action(() => refresh(more: true)),
  );

  Widget warning(MapEntry<String, int> entry) {
    final mms = entry.key == 'mms';
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: RCard(
        children: [
          REntry(
            LucideIcons.triangleAlert,
            t(mms ? 'smsMmsMissed' : 'smsStoreFailed'),
            iconColor: context.rc.warn,
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                RHint(formatChatTime(entry.value)),
                const SizedBox(height: 4),
                RHint(
                  t(mms ? 'smsMmsRecover' : 'smsStoreRecover'),
                  color: context.rc.warn,
                ),
              ],
            ),
          ),
          if (mms) defaults(),
          REntry(
            LucideIcons.x,
            t('smsDismissWarning'),
            onTap: busy
                ? null
                : () => action(() async {
                    await api.acknowledge(entry.key, entry.value);
                    if (mounted) await refresh();
                  }),
          ),
        ],
      ),
    );
  }

  void updateSearch(String value) {
    debounce?.cancel();
    generation++;
    setState(() {
      rows = [];
      pins = [];
      people = {};
      drafts = [];
      older = false;
    });
    if (value.isEmpty) {
      unawaited(refresh());
    } else {
      debounce = Timer(
        const Duration(milliseconds: 280),
        () => unawaited(refresh()),
      );
    }
  }

  void switchFolder(String next) {
    debounce?.cancel();
    FocusScope.of(context).unfocus();
    setState(() {
      reset();
      search.clear();
      drafts = [];
      folder = next;
    });
    unawaited(refresh());
  }

  Future<void> organize(String op) => action(() async {
    await api.organize(op, thread ?? 0, address.text);
    if (!mounted) return;
    if (const {'pin', 'unpin', 'mute', 'unmute'}.contains(op)) {
      if (op == 'mute' || op == 'unmute') setState(() => muted = op == 'mute');
      await refresh();
    } else if (op.startsWith('filter')) {
      await refresh();
    } else {
      switchFolder('inbox');
    }
  });

  Future<void> finishDraft(bool save) => action(() async {
    setState(() => discard = false);
    if (save) {
      await api.saveDraft(draftId, address.text, body.text, selected);
    } else if (draftId.isNotEmpty) {
      await api.deleteDraft(draftId);
    }
    if (mounted) switchFolder(save ? 'drafts' : folder);
  }, 'smsDraftError');

  void resumeDraft(SavedSms saved) {
    FocusScope.of(context).unfocus();
    generation++;
    setState(() {
      reset();
      search.clear();
      thread = 0;
      draftId = saved.id;
      address.text = saved.address;
      body.text = saved.body;
      selected = access!.sims.containsKey(saved.sim) ? saved.sim : null;
      if (selected == null) issue = 'smsNoSim';
    });
    if (access?.contacts == true) {
      unawaited(resolvePeople(generation, [saved.address]));
    }
  }

  void openMms() {
    FocusScope.of(context).unfocus();
    setState(() => mmsOpen = true);
  }

  Widget mmsButton() => IntrinsicWidth(
    child: RBtn(
      text: t('mmsTitle'),
      sm: true,
      icon: LucideIcons.picture,
      kind: RBtnKind.ghost,
      onTap: busy ? null : openMms,
    ),
  );

  Widget folderControls() => Padding(
    padding: const EdgeInsets.only(top: 6, bottom: 10),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: RField(
                controller: search,
                search: true,
                maxLength: 100,
                enabled: !busy,
                hint: t('smsSearch'),
                label: t('smsSearch'),
                onChanged: updateSearch,
                textInputAction: TextInputAction.search,
              ),
            ),
            if (search.text.isNotEmpty)
              icon(LucideIcons.x, 'cancel', () {
                search.clear();
                updateSearch('');
              }),
          ],
        ),
        const SizedBox(height: 10),
        folderPicker(),
      ],
    ),
  );

  Widget folderPicker() {
    final c = context.rc;
    final mq = MediaQuery.of(context);
    final scale = mq.textScaler.scale(14) / 14;
    final compact = mq.size.height - mq.viewInsets.bottom < 460;
    final entries = [...labels.entries, const MapEntry('mms', 'mmsTitle')];
    Widget item(MapEntry<String, String> e) {
      final selected = folder == e.key;
      final color = selected ? c.onAccent : c.text;
      return Pressable(
        label: t(e.value),
        selected: selected,
        radius: 10,
        onTap: busy
            ? null
            : e.key == 'mms'
            ? openMms
            : () => switchFolder(e.key),
        builder: (_, pressed) => Container(
          constraints: const BoxConstraints(minHeight: 40),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          decoration: BoxDecoration(
            color: selected
                ? c.accent
                : pressed
                ? c.surface2
                : null,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (e.key == 'mms') ...[
                Lucide(LucideIcons.picture, size: 16, color: color),
                const SizedBox(width: 5),
              ],
              Flexible(
                child: Text(
                  t(e.value),
                  textAlign: TextAlign.center,
                  style: rs(context, RipploText.btnSm, color),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return RCard(
      children: [
        Padding(
          padding: const EdgeInsets.all(4),
          child: LayoutBuilder(
            builder: (context, bounds) {
              if (compact) {
                return SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final e in entries) IntrinsicWidth(child: item(e)),
                    ],
                  ),
                );
              }
              final columns = bounds.maxWidth >= 540 * scale
                  ? 6
                  : bounds.maxWidth >= 260 * scale
                  ? 3
                  : 2;
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (int i = 0; i < entries.length; i += columns)
                    Row(
                      children: [
                        for (final e in entries.skip(i).take(columns))
                          Expanded(child: item(e)),
                      ],
                    ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  Widget draftList() {
    final c = context.rc;
    return ListView(
      children: [
        RHint(t('smsDraftHint')),
        if (drafts.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 20),
            child: RHint(
              t(search.text.isEmpty ? 'smsFolderEmpty' : 'smsNoMatches'),
            ),
          ),
        for (final draft in drafts)
          RListRow(
            onTap: busy ? null : () => resumeDraft(draft),
            children: [
              RIconFrame(LucideIcons.pencil, color: c.accent),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    RListName(
                      people[draft.address]?.name ??
                          (draft.address.isEmpty ? t('smsNew') : draft.address),
                    ),
                    Text(
                      draft.body,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: rs(context, RipploText.rowHint, c.text2),
                    ),
                  ],
                ),
              ),
              Text(
                formatChatTime(draft.date),
                style: rs(context, RipploText.sub, c.text2),
              ),
            ],
          ),
      ],
    );
  }

  Widget conversations() {
    final warnings =
        access!.warnings.entries
            .where((_) => folder == 'inbox' && search.text.isEmpty)
            .toList()
          ..sort((a, b) => b.value.compareTo(a.value));
    final first = <int, SmsRow>{};
    final unread = <int, int>{};
    final seen = <int>{};
    for (final m in [...pins, ...rows]) {
      if (!seen.add(m.id)) continue;
      first.putIfAbsent(m.thread, () => m);
      if (m.unread) unread[m.thread] = (unread[m.thread] ?? 0) + 1;
    }
    final list = first.values.toList();
    final c = context.rc;
    return ListView.builder(
      key: ValueKey((folder, search.text)),
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: warnings.length + list.length + 1,
      itemBuilder: (context, index) {
        if (index < warnings.length) return warning(warnings[index]);
        final i = index - warnings.length;
        if (i == list.length) {
          if (older) return moreButton();
          return list.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(24),
                  child: RHint(
                    t(
                      search.text.isNotEmpty
                          ? 'smsNoMatches'
                          : folder == 'inbox'
                          ? 'smsEmpty'
                          : 'smsFolderEmpty',
                    ),
                  ),
                )
              : const SizedBox.shrink();
        }
        final row = list[i];
        final count = unread[row.thread] ?? 0;
        return RListRow(
          onTap: busy ? null : () => open(row),
          children: [
            portrait(row.address, count > 0),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  RListName(
                    people[row.address]?.name ??
                        (row.address.isEmpty ? t('smsUnknown') : row.address),
                  ),
                  Text(
                    row.body,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: rs(context, RipploText.rowHint, c.text2),
                  ),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  formatChatTime(row.time),
                  style: rs(context, RipploText.sub, c.text2),
                ),
                if (folder == 'inbox' && access!.pins.contains(row.thread))
                  Text(
                    t('smsPinned'),
                    style: rs(context, RipploText.sub, c.accent),
                  ),
                if (row.muted)
                  Text(
                    t('smsMuted'),
                    style: rs(context, RipploText.sub, c.text2),
                  ),
                if (count > 0) RBadge('$count'),
              ],
            ),
          ],
        );
      },
    );
  }

  Widget bubble(SmsRow m) {
    final c = context.rc;
    final incoming = m.incoming;
    final receipt = ReceiptState.forSms(m.label);
    final color = receipt == ReceiptState.failed ? c.danger : c.text2;
    final label = [
      formatChatTime(m.time),
      if (access!.sims[m.sim] != null && access!.sims[m.sim]! > 0)
        simName(m.sim),
      if (!incoming) t(m.label),
    ].join(' · ');
    return Container(
      alignment: incoming ? Alignment.centerLeft : Alignment.centerRight,
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: FractionallySizedBox(
        widthFactor: .86,
        child: Column(
          crossAxisAlignment: incoming
              ? CrossAxisAlignment.start
              : CrossAxisAlignment.end,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: incoming ? c.surface2 : c.accent,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Text(
                m.body,
                style: rs(
                  context,
                  RipploText.body,
                  incoming ? c.text : c.onAccent,
                ),
              ),
            ),
            const SizedBox(height: 4),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(label, style: rs(context, RipploText.sub, color)),
                ),
                if (!incoming) ...[
                  const SizedBox(width: 4),
                  MessageReceipt(state: receipt, color: color),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget composer() {
    final c = context.rc;
    final status = access!;
    final reply = thread != 0;
    final allowed = !reply || normalizePhone(address.text) != null;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: gapped(
            [
              if (!allowed)
                RHint(t('smsNoReply'))
              else ...[
                if (!reply)
                  Row(
                    children: [
                      Expanded(
                        child: RField(
                          controller: address,
                          enabled: !busy,
                          hint: t('simNumber'),
                          onChanged: (_) => setState(() => people = {}),
                          keyboardType: TextInputType.phone,
                          maxLength: 64,
                        ),
                      ),
                      icon(LucideIcons.users, 'simPick', pick),
                    ],
                  ),
                if (status.sims.isEmpty) RHint(t('smsNoSim'), color: c.warn),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    mmsButton(),
                    for (final id in status.sims.keys)
                      SimChoice(
                        simName(id),
                        selected: selected == id,
                        onTap: busy
                            ? null
                            : () => setState(() => selected = id),
                      ),
                    if (!status.phone)
                      IntrinsicWidth(
                        child: RBtn(
                          sm: true,
                          text: t('smsSimPermission'),
                          kind: RBtnKind.ghost,
                          onTap: busy
                              ? null
                              : () => setState(() => settings = true),
                        ),
                      ),
                  ],
                ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: RField(
                        controller: body,
                        hint: t('smsBody'),
                        maxLength: 1000,
                        maxLines: 3,
                        enabled: !busy,
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    RIconBtn(
                      icon: LucideIcons.send,
                      label: t('smsReview'),
                      color: c.accent,
                      onTap:
                          busy || body.text.trim().isEmpty || selected == null
                          ? null
                          : prepare,
                    ),
                  ],
                ),
              ],
            ],
            8,
            vertical: true,
          ),
        ),
      ),
    );
  }

  Widget confirmation(_Review r) => RSheet(
    label: t('smsConfirm'),
    onDismiss: back,
    children: [
      RSheetTitle(t('smsConfirm')),
      RCard(
        children: [
          REntry(
            LucideIcons.simCard,
            '${r.number} · ${simName(r.sub)}',
            subtitle: RHint(t('simSegments', {'n': r.parts})),
          ),
          RRow(
            children: [
              Expanded(
                child: Text(r.text, style: rs(context, RipploText.body)),
              ),
            ],
          ),
        ],
      ),
      RCard(
        children: [
          REntry(
            LucideIcons.checkCheck,
            t('smsReport'),
            trailing: RSwitch(
              label: t('smsReport'),
              value: requestReport,
              onChanged: busy
                  ? null
                  : (value) => setState(() => requestReport = value),
            ),
          ),
          RRow(children: [Expanded(child: RHint(t('smsReportHint')))]),
        ],
      ),
      RHint(t('smsCaution'), color: context.rc.warn),
      const SizedBox(height: 16),
      CarrierActions(
        cancel: RBtn(
          text: t('cancel'),
          kind: RBtnKind.ghost,
          onTap: busy ? null : back,
        ),
        confirm: RBtn(text: t('smsSend'), onTap: busy ? null : () => send(r)),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final status = access;
    final active = status?.ready == true && !settings;
    if (mmsOpen && active) {
      return MmsView(
        access: status!,
        service: api,
        initialAddress: inbox ? null : address.text,
        initialSim: selected,
        onBack: () => setState(() => mmsOpen = false),
      );
    }
    final inThread = active && !inbox;
    final c = context.rc;
    return PopScope(
      canPop:
          inbox &&
          !settings &&
          !busy &&
          search.text.isEmpty &&
          folder == 'inbox',
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) back();
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: RPage(
              full: true,
              children: [
                RHdr(
                  children: [
                    icon(LucideIcons.chevronLeft, 'back', back),
                    if (inThread && people.containsKey(address.text))
                      portrait(address.text, false),
                    if (inThread)
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            RListName(
                              people[address.text]?.name ??
                                  (thread == 0
                                      ? t('smsNew')
                                      : address.text.isEmpty
                                      ? t('smsUnknown')
                                      : address.text),
                            ),
                            RHint(
                              people.containsKey(address.text)
                                  ? address.text
                                  : t('smsCarrier'),
                            ),
                          ],
                        ),
                      )
                    else
                      RHdrTitle(
                        t('smsTitle'),
                        sub: active ? t('smsHistory') : null,
                      ),
                    if (active && inbox)
                      icon(LucideIcons.pencil, 'smsNew', () => open()),
                    if (active)
                      icon(
                        LucideIcons.settings,
                        'settings',
                        () => setState(() => settings = true),
                      ),
                    if (!active || inbox)
                      icon(
                        LucideIcons.refreshCw,
                        'refresh',
                        () => action(refresh),
                      ),
                  ],
                ),
                if (issue != null) RHint(t(issue!), color: c.danger),
                if (!active)
                  Expanded(child: setup(status))
                else if (inbox) ...[
                  folderControls(),
                  Expanded(
                    child: folder == 'drafts' ? draftList() : conversations(),
                  ),
                ] else ...[
                  if (MediaQuery.viewInsetsOf(context).bottom == 0 &&
                      (search.text.isNotEmpty || rows.any((r) => r.unread)))
                    RCard(
                      children: [
                        if (search.text.isNotEmpty)
                          REntry(
                            LucideIcons.messageCircle,
                            t('smsAllThread'),
                            onTap: busy
                                ? null
                                : () {
                                    search.clear();
                                    updateSearch('');
                                  },
                          ),
                        if (rows.any((r) => r.unread))
                          REntry(
                            LucideIcons.checkCheck,
                            t('smsRead'),
                            onTap: busy
                                ? null
                                : () => action(() async {
                                    await api.markRead(
                                      thread!,
                                      rows.first.id,
                                      rows
                                          .where((r) => r.unread)
                                          .map((r) => r.id)
                                          .toList(),
                                    );
                                    if (mounted) await refresh();
                                  }),
                          ),
                      ],
                    ),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, bounds) => Column(
                        children: [
                          Expanded(
                            child: ListView.builder(
                              key: ValueKey(thread),
                              controller: scroll,
                              reverse: true,
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              itemCount: rows.length + (older ? 1 : 0),
                              itemBuilder: (_, i) => i == rows.length
                                  ? moreButton()
                                  : bubble(rows[i]),
                            ),
                          ),
                          if (thread != 0 &&
                              (folder == 'spam' || folder == 'blocked'))
                            RBtn(
                              text: t(
                                folder == 'spam' ? 'smsNotSpam' : 'smsUnblock',
                              ),
                              onTap: busy || address.text.trim().isEmpty
                                  ? null
                                  : () => organize(
                                      folder == 'spam' ? 'allow' : 'clear',
                                    ),
                            )
                          else
                            ConstrainedBox(
                              constraints: BoxConstraints(
                                maxHeight: bounds.maxHeight,
                              ),
                              child: SingleChildScrollView(child: composer()),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (review case final r?) confirmation(r),
          if (discard)
            RSheet(
              onDismiss: back,
              children: [
                RSheetTitle(t('smsDiscard')),
                RHint(t('smsDraftHint')),
                const SizedBox(height: 14),
                if (body.text.trim().isNotEmpty)
                  RBtn(
                    text: t('smsSaveDraft'),
                    onTap: busy ? null : () => finishDraft(true),
                  ),
                const SizedBox(height: 8),
                RBtn(
                  text: t('smsDiscardYes'),
                  kind: RBtnKind.danger,
                  onTap: busy ? null : () => finishDraft(false),
                ),
                const SizedBox(height: 8),
                RBtn(
                  text: t('cancel'),
                  kind: RBtnKind.ghost,
                  onTap: busy ? null : back,
                ),
              ],
            ),
        ],
      ),
    );
  }
}
