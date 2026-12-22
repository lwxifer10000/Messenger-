import 'dart:async';
import 'package:material_ui/material_ui.dart';
import '../../core/app_instances.dart' as api;
import '../../core/private_vault.dart';
import '../../mesh/native_mesh_bridge.dart' show RecoveryPrivacy;
import '../../translations.dart';
import '../shared_widgets.dart';
import '../ui_request_state.dart';
import 'recovery_window.dart';

String _l(String en, String ro) => locale.value == 'ro' ? ro : en;

bool _opening = false;
Future<void> showPrivateVault(BuildContext context) async {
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
    session = await vault.open(() => device.authenticate(t('unlockReason')));
    if (!context.mounted ||
        session == null ||
        !session.valid ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    ui.hideTabs = true;
    await showGeneralDialog<void>(
      context: context,
      transitionDuration: Duration.zero,
      pageBuilder: (ctx, _, _) => VaultPage(
        vault: vault,
        session: session,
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

/// In PIN mode this is a child of the lock screen. Never unlock the shell or
/// read contacts, private rooms, or primary notes in that mode.
class VaultPage extends StatefulWidget {
  const VaultPage({
    super.key,
    required this.vault,
    required this.onExit,
    this.session,
  });
  final PrivateVault vault;
  final Notebook? session;
  final VoidCallback onExit;
  @override
  State<VaultPage> createState() => _VaultPageState();
}

class _VaultPageState extends State<VaultPage> with WidgetsBindingObserver {
  final text = TextEditingController(), repeat = TextEditingController();
  Notebook? book;
  List<String> notes = [];
  List<Map<String, dynamic>> rooms = [];
  String? selected, error;
  bool busy = false, configured = false, closed = false, setup = false;
  int duration = 0, revision = -1;
  int? deleting;
  Timer? pulse, idle;
  bool get main => widget.session != null && book?.alternate == false;
  PrivateRooms? get service => main ? api.core.privateRooms : null;

  @override
  void initState() {
    super.initState();
    book = widget.session;
    WidgetsBinding.instance.addObserver(this);
    _reset();
    if (book != null) unawaited(_run(() async {}));
    pulse = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || closed) return;
      if (widget.vault.closed || (book != null && !book!.valid)) {
        _exit();
        return;
      }
      if (!main) return;
      final now = DateTime.now().millisecondsSinceEpoch;
      if (rooms.any((e) => e['end'] != 0 && e['end'] <= now)) {
        setState(() {
          rooms.removeWhere((e) => e['end'] != 0 && e['end'] <= now);
          if (selected != null &&
              selected != 'new' &&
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
    repeat.clear();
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
    repeat.dispose();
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
      final store = service;
      final version = store?.revision ?? 0;
      final list = await store?.list(current, selected: selected ?? '');
      final exists = main && await widget.vault.configured;
      if (!mounted || closed || !current.valid) return;
      notes = values;
      rooms = list ?? [];
      revision = version;
      configured = exists;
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
    repeat.clear();
    deleting = null;
    setup = false;
    selected = id;
    error = null;
  }

  String _name(String id) =>
      api.core.contactOf(id)?.name ?? _l('Unavailable', 'Indisponibil');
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

  List<Widget> _pin() => [
    RHint(
      setup
          ? _l(
              '8–16 digits, different from your device PIN. Opens only a separate local notebook from App Lock. No recovery.',
              '8–16 cifre, diferite de PIN-ul telefonului. Deschide doar un caiet local separat din ecranul de blocare. Fără recuperare.',
            )
          : _l('Enter PIN', 'Introdu PIN-ul'),
    ),
    RField(
      privateInput: true,
      controller: text,
      obscure: true,
      keyboardType: TextInputType.number,
      maxLength: 16,
      enabled: !busy,
      hint: 'PIN',
    ),
    if (setup)
      RField(
        privateInput: true,
        controller: repeat,
        obscure: true,
        keyboardType: TextInputType.number,
        maxLength: 16,
        enabled: !busy,
        hint: _l('Repeat PIN', 'Repetă PIN-ul'),
      ),
    _button(setup ? _l('Save PIN', 'Salvează PIN-ul') : t('unlock'), () async {
      final pin = text.text;
      final confirmation = repeat.text;
      text.clear();
      repeat.clear();
      if (setup) {
        if (!PrivateVault.validPin(pin) || pin != confirmation) {
          error = _l(
            'Check the length and repeat the same PIN.',
            'Verifică lungimea și repetă același PIN.',
          );
          return;
        }
        await widget.vault.configure(book!, pin);
        setup = false;
      } else {
        final opened = await widget.vault.enter(pin);
        if (opened == null) throw StateError('locked');
        if (!mounted || closed) {
          opened.lock();
          return;
        }
        book = opened;
      }
    }),
  ];

  List<Widget> _home() => [
    if (main) ...[
      RHint(
        _l(
          'Device only. Excluded from ordinary backups. Existing chats are unchanged. Private messages require compatible apps and paired SimpleX.',
          'Doar pe acest telefon. Exclus din copiile obișnuite. Conversațiile existente rămân neschimbate. Mesajele private necesită aplicații compatibile și asociere SimpleX.',
        ),
      ),
      RCard(
        children: [
          for (final row in rooms)
            REntry(
              LucideIcons.lock,
              _name(row['peer']),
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
      if (api.state.settings.appLock && !configured)
        REntry(
          LucideIcons.keyRound,
          _l('Set alternate PIN', 'Configurează PIN alternativ'),
          onTap: busy
              ? null
              : () => setState(() {
                  _select(null);
                  setup = true;
                }),
        ),
      if (!api.state.settings.appLock)
        RHint(
          _l(
            'Enable App Lock to configure an alternate PIN.',
            'Activează blocarea aplicației pentru a configura un PIN alternativ.',
          ),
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
    return [
      RLabel(_name(row['peer'])),
      RHint(_remaining(row)),
      for (final m in row['messages'] as List)
        RCard(
          pad: true,
          children: [
            RHint(m['mine'] == true ? _l('You', 'Tu') : _name(row['peer'])),
            Text(m['text'] as String),
            if (m['mine'] == true)
              if (m['saved'] == true)
                RHint(
                  _l(
                    'Saved by recipient',
                    'Salvat pe telefonul destinatarului',
                  ),
                )
              else
                _button(
                  _l('Unconfirmed · Retry', 'Neconfirmat · Reîncearcă'),
                  () => service!.retry(book!, selected!, m['id']),
                ),
          ],
        ),
      RField(
        privateInput: true,
        controller: text,
        maxLength: 2000,
        enabled: !busy,
        hint: _l('Private message', 'Mesaj privat'),
      ),
      _button(_l('Send', 'Trimite'), () async {
        await service!.send(book!, selected!, text.text);
        if (mounted && !closed) text.clear();
      }),
    ];
  }

  @override
  Widget build(BuildContext context) {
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
                    Expanded(
                      child: RLabel(
                        main ? 'Secure Vault' : _l('Notes', 'Notițe'),
                      ),
                    ),
                    RBtn(
                      text: t('close'),
                      sm: true,
                      kind: RBtnKind.ghost,
                      onTap: _exit,
                    ),
                  ],
                ),
                if (selected != null || setup)
                  RBtn(
                    text: _l('Back', 'Înapoi'),
                    kind: RBtnKind.ghost,
                    onTap: busy ? null : () => setState(() => _select(null)),
                  ),
                if (error != null) RHint(error!, color: context.rc.danger),
                if (book == null || setup)
                  ..._pin()
                else if (selected == 'new')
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
