import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../l10n/dil.dart';
import '../mcp/mcp_servers.dart';

/// Something Yankı is about to change, put before the person.
class AjanApprovalAsk {
  AjanApprovalAsk(this.title, this.detail, {this.server, this.tool});

  final String title;

  /// What exactly is done: the tool's arguments, one per line.
  final String detail;

  /// The MCP server and the tool (its own name) asked about, for "hep izin
  /// ver"; null for a tool that is no server's.
  final String? server, tool;

  /// When it was put to the person: words said before it are no answer.
  final at = DateTime.now();
  final _done = Completer<bool>();

  bool get canAllowAlways => server != null && tool != null;
}

/// The person's yes before a tool that changes something runs. Reading
/// tools never come here (19.12.2026: "okuma uçları asla onay
/// zorlamamalı").
///
/// The yes is said or pressed, wherever Yankı is:
/// - said: "evet", "onayla", "tamam" in the person's own words as the
///   voice service heard them ([heard], from the conversation's input
///   transcript, never from what the model says, so a page or a tool's
///   answer cannot approve itself);
/// - pressed: on the full screen, on the orb, or on a desktop
///   notification when no window is open;
/// - "hep izin ver": the tool runs without asking from then on
///   ([McpServers.setAllowed]; taken back in Settings › MCP sunucuları).
class AjanApprovals extends ChangeNotifier {
  AjanApprovals._() : _save = McpServers.instance.setAllowed;

  @visibleForTesting
  AjanApprovals.forTest(this._save);

  final Future<void> Function(String, String, bool) _save;
  static final instance = AjanApprovals._();

  /// How long an unanswered ask waits before it counts as no.
  static const wait = Duration(minutes: 2);

  /// Yankı's windows shown (full screen or orb), where the ask is shown;
  /// with none, a desktop notification asks.
  int shown = 0;
  AjanApprovalAsk? asking;

  /// Asks one after another: two changing tools called at once each get
  /// their own answer (22.12.2026: the first was refused unasked).
  Future<void>? _line;

  /// Counts the times everything waiting was let go ([cancel]).
  int _round = 0;

  /// The person's answer (false when it is not given in [wait]).
  Future<bool?> request(
    String title,
    String detail, {
    String? server,
    String? tool,
  }) async {
    final before = _line, round = _round;
    final mine = Completer<void>();
    final line = _line = mine.future;
    AjanApprovalAsk? ask;
    try {
      if (before != null) await before;
      if (round != _round) return false;
      ask = asking = AjanApprovalAsk(title, detail, server: server, tool: tool);
      notifyListeners();
      if (shown == 0) unawaited(_notify(ask));
      return await ask._done.future.timeout(wait, onTimeout: () => false);
    } finally {
      if (ask != null && identical(asking, ask)) {
        asking = null;
        notifyListeners();
      }
      if (identical(_line, line)) _line = null;
      mine.complete();
    }
  }

  void approve(AjanApprovalAsk ask) => _end(ask, true);

  /// No to [ask]; without one, to the open ask and every one waiting
  /// behind it (the conversation or its window is over).
  void cancel([AjanApprovalAsk? ask]) {
    if (ask == null) _round++;
    _end(ask ?? asking, false);
  }

  /// Yes, and never ask about this tool again.
  Future<void> allowAlways(AjanApprovalAsk ask) async {
    if (!identical(asking, ask)) return;
    if (ask.canAllowAlways) {
      await _save(ask.server!, ask.tool!, true);
    }
    _end(ask, true);
  }

  void _end(AjanApprovalAsk? ask, bool ok) {
    if (ask == null || !identical(asking, ask)) return;
    asking = null;
    if (!ask._done.isCompleted) ask._done.complete(ok);
    notifyListeners();
  }

  /// What the person said while an ask is open: a yes or a no in it ends
  /// the ask. True when it was taken as the answer.
  bool heard(String said, AjanApprovalAsk? ask) {
    if (ask == null || !identical(asking, ask)) return false;
    switch (answerIn(said, about: '${ask.tool ?? ''} ${ask.title}')) {
      case true:
        approve(ask);
        return true;
      case false:
        cancel(ask);
        return true;
      case null:
        return false;
    }
  }

  static const _yes = {
    'evet', 'onayla', 'onaylıyorum', 'onay', 'tamam', 'olur', 'yap', //
    'tabii', 'tabi', 'elbette', 'aynen',
    'yes', 'yeah', 'approve', 'confirm', 'okay', 'ok', 'sure', 'ahead',
  };

  /// Said around a yes, changing nothing in it.
  static const _around = {
    'lütfen', 'hemen', 'şimdi', 'hadi', 'haydi', 'ki', 'bunu', 'onu', //
    'devam', 'et', 'please', 'it', 'now', 'do', 'go', 'that',
  };

  /// The ask's own act said with the yes ("evet, gönder"): what the tool's
  /// name or title must hold for each. Another act ("evet, sil" to an SMS)
  /// is no answer.
  static final _acts = {
    for (final MapEntry(:key, :value) in const {
      'gönder yolla at mesajı mesaj send': 'sms|send|write|gönder',
      'ara arayın call': 'dial|chat_call|telefonla ara',
      'ekle kaydet yaz add save': 'add|ekle|put',
      'sil kaldır delete remove': 'remove|delete|sil|kaldır',
      'kur yükle install': 'install|kur',
      'güncelle update': 'update|guncelle|güncelle',
      'değiştir düzenle change': 'edit|change|_set|değiştir',
      'çal çaldır ring': 'ring|çaldır',
      'oynat play': 'play|oynat',
      'göster yansıt show': 'cast_start|göster',
      'durdur': 'stop|durdur',
      'indir download': 'indir|download',
    }.entries)
      for (final w in key.split(' ')) w: RegExp(value),
  };
  static const _no = {
    'hayır', 'vazgeç', 'iptal', 'yapma', 'dur', 'istemiyorum', 'olmaz', //
    'no', 'cancel', 'stop', "don't", 'nope',
  };

  /// True only for a whole, explicit yes: every word of it is a yes, a
  /// word around one ("lütfen"), or the asked act itself, named by [about]
  /// (0.2.1 took "evet" but not "evet, gönder"). False for a no with no
  /// yes in it; null, no answer, for anything else.
  @visibleForTesting
  static bool? answerIn(String said, {String about = ''}) {
    final words = said
        .replaceAll('İ', 'i')
        .replaceAll('I', 'ı')
        .toLowerCase()
        .replaceAll(RegExp(r"[.,!…\s]+"), ' ')
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    if (words.isEmpty || words.length > 6) return null;
    final yes = words.any(_yes.contains);
    if (yes) {
      final act = about.replaceAll('İ', 'i').toLowerCase();
      final whole = words.every(
        (w) =>
            _yes.contains(w) ||
            _around.contains(w) ||
            (_acts[w]?.hasMatch(act) ?? false),
      );
      return whole ? true : null;
    }
    return words.any(_no.contains) ? false : null;
  }

  /// No window open: the ask as a desktop notification with its buttons
  /// (`notify-send --wait`; Plasma shows the actions).
  Future<void> _notify(AjanApprovalAsk ask) async {
    try {
      final p = await Process.start('notify-send', [
        '--app-name=LifeOS Yankı',
        '--icon=tr.com.lifeos.Yanki',
        '--urgency=critical',
        '--wait',
        '--action=evet=${l('Onayla')}',
        if (ask.canAllowAlways) '--action=hep=${l('Hep izin ver')}',
        '--action=hayir=${l('Vazgeç')}',
        l('Yankı onay istiyor: {0}', [ask.title]),
        ask.detail,
      ]);
      unawaited(ask._done.future.then((_) => p.kill()));
      final out = await p.stdout
          .transform(const SystemEncoding().decoder)
          .join();
      if (!identical(asking, ask)) return;
      switch (out.trim()) {
        case 'evet':
          approve(ask);
        case 'hep':
          await allowAlways(ask);
        case 'hayir':
          cancel(ask);
      }
    } catch (_) {
      // No notify-send: the ask is still answered by voice.
    }
  }
}
