import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// SMS bodies live in Android's provider, outside the Messenger vault,
/// backups and network transports. The shared inbox holds a transient page.
class SmsRow {
  SmsRow(Map row)
    : id = row['id'] as int,
      thread = row['thread'] as int,
      address = row['address'] as String,
      body = row['body'] as String,
      time = row['date'] as int,
      kind = row['type'] as int,
      muted = row['muted'] == true,
      read = row['read'] as bool,
      sim = row['sim'] as int,
      rule = row['rule'] as String? ?? '',
      status = row['status'] as int? ?? -1;
  final int id, thread, time, kind, sim, status;
  final String address, body, rule;
  final bool read, muted;
  bool get incoming => kind == 1;
  bool get unread => incoming && !read;
  String get label => switch (kind) {
    1 => 'smsIncoming',
    2 => switch (status) {
      0 => 'smsDelivered',
      32 => 'smsUnconfirmed',
      64 => 'smsUndelivered',
      _ => 'smsSent',
    },
    5 => 'smsFailed',
    _ => 'smsPending',
  };
}

class SmsAccess {
  SmsAccess(Map value)
    : available = value['available'] == true,
      role = value['role'] == true,
      ready = value['role'] == true && value['ready'] == true,
      mmsReceive = value['mmsReceive'] == true,
      phone = value['phone'] == true,
      contacts = value['contacts'] == true,
      channels = value['channels'] == true,
      pins = (value['pins'] as List? ?? const []).whereType<int>().toSet(),
      filter = value['filter'] == true,
      defaultId = value['defaultId'] as int? ?? -1,
      warnings = {
        for (final entry in (value['warnings'] as Map? ?? const {}).entries)
          if (const {'mms', 'lostSms'}.contains(entry.key) &&
              entry.value is int &&
              entry.value > 0)
            entry.key as String: entry.value as int,
      },
      sims = {
        for (final m in (value['sims'] as List? ?? const []).whereType<Map>())
          if ((m['id'] as int) >= 0) m['id'] as int: m['slot'] as int,
      };
  final bool available,
      role,
      ready,
      mmsReceive,
      phone,
      filter,
      contacts,
      channels;
  final Set<int> pins;
  final int defaultId;
  final Map<int, int> sims;
  final Map<String, int> warnings;
  int? get preferred => sims.containsKey(defaultId)
      ? defaultId
      : sims.keys.length == 1
      ? sims.keys.first
      : null;
}

typedef SmsDraft = ({String address, String body, bool invalid, bool inbox});

class SavedSms {
  SavedSms(Map row)
    : id = row['id'] as String,
      address = row['address'] as String,
      body = row['body'] as String,
      sim = row['sim'] as int,
      date = row['date'] as int;
  final String id, address, body;
  final int sim, date;
}

class SmsPerson {
  SmsPerson(Map row)
    : name = row['name'] as String,
      photo = row['photo'] as Uint8List?;
  final String name;
  final Uint8List? photo;
}

class NativeSms extends ChangeNotifier {
  static const channel = MethodChannel('messenger/nativeSms');
  static const page = 60;
  SmsDraft? _draft;
  SmsRow? _direct;
  SmsRow? takeThread() {
    final row = _direct;
    _direct = null;
    return row;
  }

  void openThread(SmsRow row) {
    _direct = row;
    _draft = null;
  }

  void compose([String number = '', String body = '']) {
    _direct = null;
    _draft = (address:number, body:body, invalid:false, inbox:false);
  }

  // The shared list may remain mounted underneath an open SMS thread.
  final _watchers = <Object>{};
  Future<void> observe(Object owner, bool enabled) async {
    if (enabled) {
      _watchers.add(owner);
      await watch(true);
    } else if (_watchers.remove(owner) && _watchers.isEmpty) {
      await watch(false);
    }
  }
  SmsDraft? take() {
    final d = _draft;
    _draft = null;
    return d;
  }

  Future<void> start(VoidCallback show) async {
    Future<void> consume() async {
      try {
        final data = await channel.invokeMapMethod<String, String>('take');
        if (data == null) return;
        _direct = null;
        _draft = (
          address: data['address'] ?? '',
          body: data['body'] ?? '',
          invalid: data['invalid'] == 'true',
          inbox: data.isEmpty,
        );
        show();
        notifyListeners();
      } on PlatformException {
        // A missing Android activity cannot launch an editor.
      }
    }

    channel.setMethodCallHandler((call) async {
      if (call.method == 'open') await consume();
      if (call.method == 'changed') notifyListeners();
    });
    await consume();
  }

  Future<SmsAccess> status() async =>
      SmsAccess(await channel.invokeMethod<Map>('status') ?? {});
  void notifyAccessChanged() => notifyListeners();

  Future<void> request(String action) async {
    if (!const {
      'role',
      'permissions',
      'mmsReceive',
      'phone',
      'settings',
      'contactsOn',
      'contactsOff',
    }.contains(action)) {
      throw ArgumentError.value(action);
    }
    await channel.invokeMethod<Object?>(action);
  }

  Future<void> watch(bool enabled) async {
    try {
      await channel.invokeMethod<void>('watch', {'enabled': enabled});
    } on PlatformException {
      // Manual refresh remains available after an observer registration failure.
    }
  }

  Future<List<SmsRow>> list(
    int thread, {
    int before = 0,
    String folder = 'inbox',
    String query = '',
  }) async {
    final values = await channel.invokeListMethod<Object?>('list', {
      'thread': thread,
      'before': before,
      'folder': folder,
      'query': query,
    });
    return (values ?? []).whereType<Map>().map(SmsRow.new).toList();
  }

  Future<List<SmsRow>> pinned(String query) async {
    final values = await channel.invokeListMethod<Object?>('pinned', {
      'query': query,
    });
    return (values ?? []).whereType<Map>().map(SmsRow.new).toList();
  }

  Future<Map<String, SmsPerson>> people(Iterable<String> addresses) async {
    final numbers = addresses.where((a) => a.isNotEmpty).toSet();
    if (numbers.isEmpty) return {};
    try {
      final values = await channel.invokeMapMethod<String, Map>('people', {
        'addresses': numbers.toList(),
      });
      return {
        for (final e in (values ?? <String, Map>{}).entries)
          if (numbers.contains(e.key)) e.key: SmsPerson(e.value),
      };
    } on PlatformException {
      return {};
    }
  }

  Future<void> contactEditor(String address) =>
      channel.invokeMethod<void>('contactEditor', {'address': address});

  Future<void> channelSettings(String address) =>
      channel.invokeMethod<void>('channelSettings', {'address': address});

  Future<void> organize(String action, int thread, String address) =>
      channel.invokeMethod<void>('organize', {
        'action': action,
        'thread': thread,
        'address': address,
      });

  Future<List<SavedSms>> drafts(String query) async {
    final values = await channel.invokeListMethod<Object?>('drafts', {
      'query': query,
    });
    return (values ?? []).whereType<Map>().map(SavedSms.new).toList();
  }

  Future<void> saveDraft(String id, String address, String body, int? sim) =>
      channel.invokeMethod<void>('saveDraft', {
        'draftId': id,
        'address': address,
        'body': body,
        'sim': sim ?? -1,
      });

  Future<void> deleteDraft(String id) =>
      channel.invokeMethod<void>('deleteDraft', {'draftId': id});

  Future<void> markRead(int thread, int through, List<int> ids) =>
      channel.invokeMethod<void>('read', {
        'thread': thread,
        'through': through,
        'ids': ids,
      });

  Future<void> acknowledge(String kind, int stamp) =>
      channel.invokeMethod<void>('ackWarning', {'kind': kind, 'stamp': stamp});

  Future<int> segments(int sim, String body) async => (await channel
      .invokeMethod<int>('segments', {'sim': sim, 'body': body}))!;

  Future<int> send(
    int sim,
    String address,
    String body,
    int parts, {
    bool report = false,
  }) async => (await channel.invokeMethod<int>('send', {
    'address': address,
    'body': body,
    'sim': sim,
    'parts': parts,
    if (report) 'report': true,
  }))!;
}

final nativeSms = NativeSms();
