import 'dart:io';

import 'package:flutter/foundation.dart';

import 'en.dart';

/// Yankı's language: Turkish, its first language, or English. Every text
/// on screen is written in Turkish and passed through [l]; on English it
/// comes from [english] (Turkish → English). A text with no English shows
/// in Turkish: nothing breaks.
class Dil {
  Dil._();

  /// 'sistem' (the computer's language), 'tr' or 'en': the person's choice
  /// (Ayarlar › Dil).
  static String choice = 'sistem';

  /// The language in use; widgets that show text listen to it.
  static final current = ValueNotifier<String>(_system());

  static bool get en => current.value == 'en';

  /// [choice] set and applied.
  static void set(String value) {
    choice = const {'tr', 'en'}.contains(value) ? value : 'sistem';
    current.value = choice == 'sistem' ? _system() : choice;
  }

  /// tr on a Turkish computer (or one that says nothing), en on any other.
  /// Only a name that is Turkish ("tr", "tr_TR"…) counts: Catalan, Czech or
  /// Welsh ("ca_", "cs_", "cy_") are not, though they too start with "c".
  static String _system([Map<String, String>? environment]) {
    final env = environment ?? Platform.environment;
    for (final key in const ['LANGUAGE', 'LC_ALL', 'LC_MESSAGES', 'LANG']) {
      final v = env[key] ?? '';
      if (v.isEmpty || v == 'C' || v == 'POSIX' || v.startsWith('C.')) {
        continue;
      }
      return v.toLowerCase().startsWith('tr') ? 'tr' : 'en';
    }
    return _fromLocale(environment == null ? Platform.localeName : '');
  }

  /// The language for the platform's locale name, when the environment
  /// said nothing: the bare "C"/"POSIX" locale says nothing either.
  static String _fromLocale(String name) {
    final n = name.toLowerCase();
    if (n.isEmpty || n == 'c' || n == 'posix' || n.startsWith('c.')) {
      return 'tr';
    }
    return n.startsWith('tr') ? 'tr' : 'en';
  }

  @visibleForTesting
  static String systemOf(Map<String, String> environment) =>
      _system(environment);

  @visibleForTesting
  static String localeOf(String name) => _fromLocale(name);
}

/// [text] in capitals, the Turkish way while Yankı speaks Turkish: i → İ
/// and ı → I. Dart's own toUpperCase knows no language and turns "Dinliyor"
/// into "DINLIYOR", which reads wrong to a Turkish eye.
String upper(String text, {bool? turkish}) {
  if (!(turkish ?? !Dil.en)) return text.toUpperCase();
  return text.replaceAll('i', 'İ').replaceAll('ı', 'I').toUpperCase();
}

/// [tr] in the language in use; `{0}`, `{1}`… are filled from [args] in
/// either language.
String l(String tr, [List<Object?> args = const []]) {
  var out = Dil.en ? (english[tr] ?? tr) : tr;
  for (var i = 0; i < args.length; i++) {
    out = out.replaceAll('{$i}', '${args[i] ?? ''}');
  }
  return out;
}
