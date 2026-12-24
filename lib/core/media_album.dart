import '../util/byte_encoding.dart';

/// One random batch per selection. Never infer membership from timestamps.
String newAlbum() => hex(random(16));

final _format = RegExp(r'^[0-9a-f]{32}:[0-9]$');
String? albumTag(Object? value) =>
    value is String && value.length == 34 && _format.hasMatch(value)
    ? value
    : null;
