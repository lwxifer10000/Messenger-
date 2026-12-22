part of 'private_vault_view.dart';

const _pipChannel = MethodChannel('messenger/callPip');

extension _AlternatePip on _VaultPageState {
  Future<bool> _pipCommand(String command, String id) async {
    try {
      return await _pipChannel.invokeMethod<bool>(command, {
            'id': id,
            'muted': av.muted,
            'mic': av.muted
                ? _l('Unmute', 'Pornește microfonul')
                : _l('Mute', 'Oprește microfonul'),
            'end': _l('End call', 'Închide apelul'),
          }) ==
          true;
    } catch (e) {
      diagLog('secondary pip ${e.runtimeType}');
      return false;
    }
  }

  Future<void> _enterMini() async {
    if (_mini != null || av.stage != SecondaryStage.live || !_mediaAllowed()) {
      return;
    }
    final id = av.pipId;
    final previous = _callOnly;
    secondaryPipAction = _pipAction;
    _mini = id;
    _callOnly = true;
    _redraw();
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || closed || _mini != id) return;
    if (!await _pipCommand('enter', id) && mounted && !closed && _mini == id) {
      _mini = null;
      secondaryPipAction = null;
      _callOnly = previous;
      error = t('callPipError');
      _redraw();
      if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        _exit();
      }
    }
  }

  bool _pipAction(String name, Object? id) {
    if (_mini == null || id != _mini || closed || !mounted) return false;
    switch (name) {
      case 'screenOff':
        secondaryPipAction = null;
        _mini = null;
        _coverActiveCall();
      case 'dismiss':
      case 'end':
        _exit();
      case 'exit':
        secondaryPipAction = null;
        _mini = null;
        _redraw();
      case 'mute':
      case 'unmute':
        if (av.active && av.muted != (name == 'mute')) av.mute();
        unawaited(_pipCommand('update', _mini!));
    }
    return true;
  }

  void _finishMini() {
    final id = _mini;
    if (id == null) return;
    _mini = null;
    secondaryPipAction = null;
    unawaited(_pipCommand('finish', id));
  }
}

class AlternatePipView extends StatelessWidget {
  const AlternatePipView(this.av, {super.key});
  final AlternateCall av;
  @override
  Widget build(BuildContext context) {
    final frames = [?av.frame, ...av.images.values];
    return ColoredBox(
      color: const Color(0xff17181b),
      child: !av.active
          ? const SizedBox.expand()
          : frames.isEmpty
          ? Center(
              child: Text(
                av.reconnecting
                    ? _l('Reconnecting…', 'Reconectare…')
                    : av.muted
                    ? _l('Muted', 'Microfon oprit')
                    : 'Messenger',
                style: const TextStyle(color: Color(0xffffffff), fontSize: 14),
              ),
            )
          : Column(
              children: [
                for (final frame in frames)
                  Expanded(child: Center(child: _PrivateFrame(frame))),
              ],
            ),
    );
  }
}
