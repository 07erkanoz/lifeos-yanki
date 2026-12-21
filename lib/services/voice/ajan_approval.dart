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

  /// The person's answer (false when it is not given in [wait]).
  Future<bool?> request(
    String title,
    String detail, {
    String? server,
    String? tool,
  }) async {
    final open = asking;
    if (open != null && !open._done.isCompleted) open._done.complete(false);
    final ask = asking = AjanApprovalAsk(
      title,
      detail,
      server: server,
      tool: tool,
    );
    notifyListeners();
    if (shown == 0) unawaited(_notify(ask));
    try {
      return await ask._done.future.timeout(wait, onTimeout: () => false);
    } finally {
      if (identical(asking, ask)) {
        asking = null;
        notifyListeners();
      }
    }
  }

  void approve(AjanApprovalAsk ask) => _end(ask, true);
  void cancel([AjanApprovalAsk? ask]) => _end(ask ?? asking, false);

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
    switch (answerIn(said)) {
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
    'evet', 'onayla', 'onaylıyorum', 'onay', 'tamam', 'olur', 'yap',
    'yes', 'yeah', 'approve', 'confirm', 'okay', 'ok', 'sure',
    'evet onaylıyorum', 'evet onayla', 'evet yap', 'tamam yap',
    'yes approve', 'yes confirm', 'yes please', 'go ahead',
  };
  static const _no = {
    'hayır', 'vazgeç', 'iptal', 'yapma', 'dur', 'istemiyorum', 'olmaz',
    'no', 'cancel', 'stop', "don't", 'nope',
  };

  /// Only a complete, explicit affirmative phrase can grant permission.
  @visibleForTesting
  static bool? answerIn(String said) {
    final words = said
        .replaceAll('İ', 'i')
        .replaceAll('I', 'ı')
        .toLowerCase()
        .replaceAll(RegExp(r"[.,!…\s]+"), ' ')
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    if (words.isEmpty || words.length > 6) return null;
    if (_yes.contains(words.join(' '))) return true;
    final yes = words.any(_yes.contains);
    final no = words.any(_no.contains);
    return no && !yes ? false : null;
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
