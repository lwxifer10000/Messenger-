import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as graphics;
import 'dart:convert' as convert;
import 'package:ripplo/core/diagnostic_log.dart';
import 'package:material_ui/material_ui.dart';
import 'private_vault.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/shared_widgets.dart';
import 'package:ripplo/ui/components/chat_document.dart';

part 'vault_preview.dart';

String _l(String en, String ro) => locale.value == 'ro' ? ro : en;
