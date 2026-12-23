import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as graphics;
import 'dart:convert' as convert;
import '../../core/diagnostic_log.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/app_instances.dart' as api;
import '../../core/private_vault.dart';
import '../../mesh/native_mesh_bridge.dart' show RecoveryPrivacy;
import '../../translations.dart';
import '../shared_widgets.dart';
import '../ui_request_state.dart';
import 'recovery_window.dart';
import 'chat_document.dart';
import '../views/conversation_view.dart';

part 'vault_preview.dart';

String _l(String en, String ro) => locale.value == 'ro' ? ro : en;

bool _opening = false;
Future<void> showPrivateVault(BuildContext context, {bool pick = false}) async {
  if (_opening) return;
  final vault = api.core.privateVault;
  final device = api.core.mesh;
  if (vault == null || device is! RecoveryPrivacy) return;
  _opening = true;
  final window = RecoveryWindow();
  Notebook? session;
  final previous = ui.hideTabs;
  try {
    await window.protect(device as RecoveryPrivacy);
    final file = pick ? await ChatDocuments.pick() : null;
    if ((pick && file == null) || !context.mounted) return;
    session = await vault.open(() => device.authenticate(t('unlockReason')));
    if (!context.mounted ||
        session == null ||
        !session.valid ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    if (file != null) {
      await vault.importFile(session, file.name, file.bytes);
      if (!context.mounted ||
          !session.valid ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        return;
      }
    }
    ui.hideTabs = true;
    await showGeneralDialog<void>(
      context: context,
      transitionDuration: Duration.zero,
      pageBuilder: (ctx, _, _) => VaultPage(
        vault: vault,
        session: session!,
        onExit: () {
          final route = ModalRoute.of(ctx);
          if (route != null && route.isActive) {
            Navigator.of(ctx).removeRoute(route);
          }
        },
      ),
    );
  } catch (_) {
    if (context.mounted) toast(t('saveFailed'));
  } finally {
    session?.lock();
    window.release();
    ui.hideTabs = previous;
    _opening = false;
  }
}

class VaultPage extends StatefulWidget {
  const VaultPage({
    super.key,
    required this.vault,
    required this.onExit,
    required this.session,
  });
  final PrivateVault vault;
  final Notebook session;
  final VoidCallback onExit;
  @override
  State<VaultPage> createState() => _VaultPageState();
}

class _VaultPageState extends State<VaultPage> with WidgetsBindingObserver {
  final text = TextEditingController();
  Notebook? book;
  List<VaultFile> files = [];
  String? openedChat;
  bool confirmRemoval = false;
  VaultFile? preview;
  VaultFile? target;
  List<String> notes = [];
  List<Map<String, dynamic>> rooms = [];
  String? selected, error;
  bool busy = false, closed = false;
  int duration = 0, revision = -1;
  int? deleting;
  Timer? pulse, idle;
  bool get main => book?.valid == true;
  PrivateRooms? get service => main ? api.core.privateRooms : null;

  @override
  void initState() {
    super.initState();
    if (!widget.session.valid) {
      closed = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onExit();
      });
      return;
    }
    book = widget.session;
    WidgetsBinding.instance.addObserver(this);
    _reset();
    if (book != null) unawaited(_run(() async {}));
    pulse = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || closed) return;
      if (widget.vault.closed || book?.valid != true) {
        _exit();
        return;
      }
      final now = DateTime.now().millisecondsSinceEpoch;
      if (rooms.any((e) => e['end'] != 0 && e['end'] <= now)) {
        setState(() {
          rooms.removeWhere((e) => e['end'] != 0 && e['end'] <= now);
          if (selected != null &&
              selected != 'new' &&
              selected != 'manage' &&
              !rooms.any((e) => e['id'] == selected)) {
            _select(null);
          }
        });
        unawaited(service?.sweep());
      }
      if (!busy && service?.revision != revision) {
        unawaited(_run(() async {}));
      } else if (rooms.any((e) => e['end'] != 0)) {
        setState(() {});
      }
    });
  }

  void _reset() {
    idle?.cancel();
    idle = Timer(const Duration(minutes: 2), _exit);
  }

  void _clear() {
    pulse?.cancel();
    idle?.cancel();
    if (book == null) widget.vault.lock();
    book?.lock();
    text.clear();

    files = [];
    target = null;
    rooms = [];
    notes = [];
    closed = true;
  }

  void _exit() {
    if (!mounted || closed) return;
    setState(_clear);
    widget.onExit();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _exit();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (!closed) _clear();
    text.dispose();

    super.dispose();
  }

  Future<void> _run(Future<void> Function() work) async {
    if (busy || closed) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await work();
      if (!mounted || closed || book == null) return;
      final current = book!;
      final values = await current.notes();
      final items = main ? await widget.vault.files(current) : <VaultFile>[];
      final store = service;
      final version = store?.revision ?? 0;
      final list = await store?.list(current, selected: selected ?? '');

      if (!mounted || closed || !current.valid) return;
      files = items;
      notes = values;
      rooms = list ?? [];
      revision = version;
    } catch (_) {
      if (mounted && !closed) {
        error = book == null
            ? _l(
                'Access unavailable. Try again later.',
                'Acces indisponibil. Încearcă mai târziu.',
              )
            : _l(
                'Operation incomplete. Check saved items before retrying.',
                'Operație incompletă. Verifică ce s-a salvat înainte de a reîncerca.',
              );
      }
    } finally {
      if (mounted && !closed) setState(() => busy = false);
    }
  }

  void _select(String? id) {
    for (final room in rooms) {
      room.remove('messages');
    }
    text.clear();

    deleting = null;

    target = null;

    selected = id;
    error = null;
  }

  String _name(String id) =>
      api.core.contactOf(id)?.name ?? _l('Unavailable', 'Indisponibil');
  String _roomName(Map row) => row['rev'] == null
      ? _name(row['peer'])
      : api.core.chatOf(row['peer'])?.name ?? _l('Group', 'Grup');
  String _remaining(Map row) {
    final end = row['end'] as int;
    return end == 0
        ? _l('Hidden chat', 'Conversație ascunsă')
        : 'Burner · ${Duration(milliseconds: (end - DateTime.now().millisecondsSinceEpoch).clamp(0, 86400000)).toString().split('.').first}';
  }

  Widget _button(
    String title,
    Future<void> Function() action, {
    bool danger = false,
  }) => RBtn(
    text: title,
    block: true,
    kind: danger ? RBtnKind.danger : RBtnKind.ghost,
    onTap: busy ? null : () => _run(action),
  );

  List<Widget> _home() => [
    if (main) ...[
      REntry(
        LucideIcons.lock,
        _l('Manage existing chats', 'Gestionează conversațiile existente'),
        opens: true,
        onTap: busy ? null : () => setState(() => _select('manage')),
      ),
      for (final c in api.state.chats.where((c) => c.vaultHidden))
        REntry(
          LucideIcons.messageCircle,
          c.type == 'group' ? c.name : _name(c.id),
          opens: true,
          onTap: busy ? null : () => setState(() => openedChat = c.id),
        ),
      RHint(
        _l(
          'Device only. Excluded from ordinary backups. Manage existing chats here. Private messages require compatible apps and paired SimpleX.',
          'Doar pe acest telefon. Exclus din copiile obișnuite. Gestionează aici conversațiile existente. Mesajele private necesită aplicații compatibile și asociere SimpleX.',
        ),
      ),
      RCard(
        children: [
          for (final row in rooms)
            REntry(
              LucideIcons.lock,
              _roomName(row),
              subtitle: RHint(_remaining(row)),
              opens: true,
              onTap: busy
                  ? null
                  : () => _run(() async {
                      _select(row['id']);
                    }),
            ),
          REntry(
            LucideIcons.messageCircle,
            _l('New private chat', 'Conversație privată nouă'),
            opens: true,
            onTap: busy ? null : () => setState(() => _select('new')),
          ),
        ],
      ),
      if (files.isNotEmpty) RLabel(_l('Private files', 'Fișiere private')),
      for (final f in files)
        RCard(
          pad: true,
          children: [
            Text(f.name),
            RHint(fileSizeLabel(f.size)),
            RBtn(
              text: _l('View', 'Vizualizează'),
              sm: true,
              onTap: busy ? null : () => setState(() => preview = f),
            ),
            if (target == f) ...[
              RHint(
                _l(
                  'Export creates a copy outside the vault.',
                  'Exportul creează o copie în afara seifului.',
                ),
              ),
              _button(_l('Export copy', 'Exportă copia'), () async {
                final data = await widget.vault.readFile(book!, f);
                if (mounted && !closed && book!.valid) {
                  final owner = book;
                  await ChatDocuments.saveBytes(
                    context,
                    f.name,
                    data,
                    current: () =>
                        !closed && identical(book, owner) && owner!.valid,
                  );
                }
              }),
              if (!confirmRemoval)
                RBtn(
                  text: t('delete'),
                  kind: RBtnKind.danger,
                  onTap: busy
                      ? null
                      : () => setState(() => confirmRemoval = true),
                )
              else
                _button(_l('Delete permanently', 'Șterge definitiv'), () async {
                  await widget.vault.deleteFile(book!, f);
                  target = null;
                }, danger: true),
              RBtn(
                text: t('cancel'),
                onTap: () => setState(() => target = null),
              ),
            ] else
              RBtn(
                text: _l('Manage', 'Gestionează'),
                onTap: busy
                    ? null
                    : () => setState(() {
                        confirmRemoval = false;
                        target = f;
                      }),
              ),
          ],
        ),
    ],
    RLabel(_l('Notes', 'Notițe')),
    RField(
      privateInput: true,
      controller: text,
      hint: _l('New note', 'Notiță nouă'),
      maxLength: 4096,
      maxLines: 3,
      enabled: !busy,
    ),
    _button(_l('Save note', 'Salvează notița'), () async {
      await book!.add(text.text);
      if (mounted && !closed) {
        text.clear();
        deleting = null;
      }
    }),
    for (int i = notes.length - 1; i >= 0; i--)
      RCard(
        pad: true,
        children: [
          Text(notes[i]),
          if (deleting == i) ...[
            _button(_l('Delete permanently', 'Șterge definitiv'), () async {
              await book!.remove(i, notes[i]);
              deleting = null;
            }, danger: true),
            RBtn(
              text: t('cancel'),
              onTap: busy ? null : () => setState(() => deleting = null),
            ),
          ] else
            RBtn(
              text: t('delete'),
              kind: RBtnKind.ghost,
              sm: true,
              onTap: busy ? null : () => setState(() => deleting = i),
            ),
        ],
      ),
  ];
  List<Widget> _create() {
    final ids = api.state.contacts.keys
        .where((id) => api.core.mobile.paired(id))
        .toList();
    return [
      RHint(
        _l(
          'Expiry starts now on both devices. Copies made by participants can survive. Choose a duration and contact.',
          'Expirarea se calculează de acum pe ambele telefoane. Participanții pot păstra copii. Alege durata și contactul.',
        ),
      ),
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final d in PrivateRooms.durations)
            RBtn(
              text: d == 0
                  ? _l('No expiry', 'Fără expirare')
                  : d == 900000
                  ? '15 min'
                  : '${d ~/ 3600000} h',
              sm: true,
              kind: d == duration ? RBtnKind.primary : RBtnKind.ghost,
              onTap: busy ? null : () => setState(() => duration = d),
            ),
        ],
      ),
      if (ids.isEmpty)
        RHint(
          _l(
            'No paired SimpleX contacts.',
            'Nu există contacte asociate prin SimpleX.',
          ),
        ),
      if (duration > 0)
        for (final g in api.state.chats)
          if (g.type == 'group' &&
              !g.excluded &&
              !g.frozen &&
              g.canPost(api.core.me.id) &&
              g.members?.isNotEmpty == true &&
              g.members!.every((p) => p is String && api.core.mobile.paired(p)))
            _button(_l('Group · ', 'Grup · ') + g.name, () async {
              final id = await service!.create(
                book!,
                g.id,
                duration: duration,
                revision: g.revision,
              );
              if (mounted && !closed) _select(id);
            }),
      for (final id in ids)
        _button(_name(id), () async {
          final room = await service!.create(book!, id, duration: duration);
          if (mounted && !closed) _select(room);
        }),
    ];
  }

  List<Widget> _thread() {
    final row = rooms.where((r) => r['id'] == selected).firstOrNull;
    if (row == null || row['messages'] == null) return [];
    final writable =
        row['rev'] == null ||
        service?.roster
                ?.call(row['peer'], row['rev'], null, false)
                ?.isNotEmpty ==
            true;
    return [
      RLabel(_roomName(row)),
      RHint(_remaining(row)),
      if (!writable)
        RHint(
          _l(
            'Membership or permissions changed. Sending is locked for this room.',
            'Componența sau permisiunile s-au schimbat. Trimiterea este blocată în această cameră.',
          ),
        ),
      for (final m in row['messages'] as List)
        RCard(
          pad: true,
          children: [
            RHint(
              m['mine'] == true
                  ? _l('You', 'Tu')
                  : _name(m['author'] ?? row['peer']),
            ),
            Text(m['text'] as String),
            if (m['pending'] is List)
              RHint(
                '${_l('Awaiting confirmations', 'Confirmări în așteptare')} · ${(m['pending'] as List).length}',
              ),
            if (m['mine'] == true)
              if (m['saved'] == true)
                RHint(
                  _l(
                    'Saved by recipient',
                    'Salvat pe telefonul destinatarului',
                  ),
                )
              else if (writable)
                _button(
                  _l('Unconfirmed · Retry', 'Neconfirmat · Reîncearcă'),
                  () => service!.retry(book!, selected!, m['id']),
                ),
          ],
        ),
      if (writable)
        RField(
          privateInput: true,
          controller: text,
          maxLength: 2000,
          enabled: !busy,
          hint: _l('Private message', 'Mesaj privat'),
        ),
      if (writable)
        _button(_l('Send', 'Trimite'), () async {
          await service!.send(book!, selected!, text.text);
          if (mounted && !closed) text.clear();
        }),
    ];
  }

  @override
  Widget build(BuildContext context) {
    if (!closed && main && preview != null) {
      final file = preview!;
      return Listener(
        onPointerDown: (_) => _reset(),
        child: VaultPreview(
          file: file,
          read: () => widget.vault.readFile(book!, file),
          back: () => setState(() => preview = null),
        ),
      );
    }
    if (!closed && main && openedChat != null) {
      final id = openedChat!;
      return Listener(
        onPointerDown: (_) => _reset(),
        child: Navigator(
          key: ValueKey(id),
          onGenerateRoute: (_) => MaterialPageRoute<void>(
            builder: (_) => ChatView(
              id: id,
              onBack: () => setState(() => openedChat = null),
            ),
          ),
        ),
      );
    }
    if (closed) return ColoredBox(color: context.rc.bg);
    return Listener(
      onPointerDown: (_) => _reset(),
      child: ColoredBox(
        color: context.rc.bg,
        child: SafeArea(
          child: Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Row(
                  children: [
                    Expanded(child: RLabel('Secure Vault')),
                    RBtn(
                      text: t('close'),
                      sm: true,
                      kind: RBtnKind.ghost,
                      onTap: _exit,
                    ),
                  ],
                ),
                if (selected != null)
                  RBtn(
                    text: _l('Back', 'Înapoi'),
                    kind: RBtnKind.ghost,
                    onTap: busy ? null : () => setState(() => _select(null)),
                  ),
                if (error != null) RHint(error!, color: context.rc.danger),
                if (main && selected == 'manage') ...[
                  RHint(
                    _l(
                      'Hiding removes a chat from the list and suppresses new message alerts. Contacts remain visible. Direct call history is hidden and caller names are masked. Group calls may still show names when open. Old notifications and backup copies may remain.',
                      'Ascunderea scoate conversația din listă și oprește alertele de mesaje noi. Contactele rămân vizibile. Istoricul apelurilor individuale este ascuns, iar numele apelantului este mascat. În apelurile de grup deschise pot apărea nume. Notificările și copiile anterioare pot rămâne.',
                    ),
                  ),
                  for (final c in api.state.chats)
                    RCard(
                      pad: true,
                      children: [
                        Text(c.type == 'group' ? c.name : _name(c.id)),
                        _button(
                          c.vaultHidden
                              ? _l('Show in chats', 'Afișează în conversații')
                              : _l('Hide in vault', 'Ascunde în seif'),
                          () => api.core.vaultVisibility(
                            book!,
                            c,
                            !c.vaultHidden,
                          ),
                        ),
                      ],
                    ),
                ] else if (selected == 'new')
                  ..._create()
                else if (selected != null)
                  ..._thread()
                else
                  ..._home(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
