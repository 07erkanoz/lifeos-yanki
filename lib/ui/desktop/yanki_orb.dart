import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:window_manager/window_manager.dart';

import '../../l10n/dil.dart';
import '../../services/voice/ajan_approval.dart';
import '../../services/voice/folio_ajan.dart';
import '../../services/voice/live_conversation.dart';
import 'ajan_skins.dart';
import 'yanki_figures.dart';

/// The voice's moment, as the figures show it.
AjanMood moodOf(FolioAjan ajan) {
  final s = ajan.voice.state;
  if (ajan.asking || s == LiveState.working || s == LiveState.thinking) {
    return AjanMood.working;
  }
  return switch (s) {
    LiveState.speaking => AjanMood.speaking,
    LiveState.listening || LiveState.waiting => AjanMood.listening,
    _ => AjanMood.idle,
  };
}

String moodWord(FolioAjan ajan) {
  if (!ajan.settings.on) return l('Ses kapalı');
  if (ajan.voice.state == LiveState.connecting) return l('Bağlanıyor');
  return switch (moodOf(ajan)) {
    AjanMood.idle => ajan.voice.active ? l('Hazır') : l('Dokun, konuş'),
    AjanMood.listening => l('Dinliyor'),
    AjanMood.speaking => l('Konuşuyor'),
    AjanMood.working => l('Çalışıyor'),
  };
}

/// Yankı made small: a pill floating over the desktop, always on top. The
/// orb lives and listens; a touch talks or stops; drag it anywhere; the
/// arrow brings back the full screen.
class YankiOrb extends StatefulWidget {
  const YankiOrb({
    super.key,
    required this.ajan,
    required this.onFull,
    required this.onClose,
  });
  final FolioAjan ajan;
  final VoidCallback onFull, onClose;

  static const size = Size(440, 132);

  @override
  State<YankiOrb> createState() => _YankiOrbState();
}

class _YankiOrbState extends State<YankiOrb>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker((_) => _frame());

  /// The orb's own time, kept apart from the ticker's: the ticker stops
  /// and starts again with the voice, and the light must not jump back.
  final _watch = Stopwatch()..start();

  /// The slow beat while nothing happens (see [_pace]).
  Timer? _slow;
  final _clock = ValueNotifier<double>(0);
  final _motion = AjanMotion();
  final _focus = FocusNode(debugLabel: 'Yankı');
  double _last = 0;
  bool _hover = false, _focused = false, _still = false, _ring = false;

  /// A frame of the calm orb this often: its slow breath reads the same,
  /// and the desktop is not woken sixty times a second for it.
  static const _idleStep = Duration(milliseconds: 66);

  FolioAjan get ajan => widget.ajan;

  @override
  void initState() {
    super.initState();
    ajan.addListener(_changed);
    Dil.current.addListener(_changed);
    // The orb is where an ask is shown when Yankı is not full screen.
    AjanApprovals.instance
      ..shown += 1
      ..addListener(_changed);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    _pace();
  }

  void _frame() {
    final t = _watch.elapsedMicroseconds / 1e6;
    final dt = (t - _last).clamp(0.0, .1);
    _last = t;
    _motion.step(t, dt * 60, moodOf(ajan), ajan.voice.level.value);
    _clock.value = t;
    // Done settling after the voice went quiet: down to the slow beat.
    if (_ticker.isActive && _calm) _pace();
  }

  /// Nothing heard or said, and every mood eased out: the orb only
  /// breathes.
  bool get _calm =>
      !ajan.voice.active &&
      moodOf(ajan) == AjanMood.idle &&
      _motion.listen + _motion.speak + _motion.work < .01;

  /// Every frame while the voice lives or a mood eases; a slow beat when
  /// calm; one still frame when the desktop asks for no animation.
  void _pace() {
    if (_still) {
      _ticker.stop();
      _slow?.cancel();
      _slow = null;
      _frame();
    } else if (!_calm) {
      _slow?.cancel();
      _slow = null;
      if (!_ticker.isActive) _ticker.start();
    } else {
      _ticker.stop();
      _slow ??= Timer.periodic(_idleStep, (_) => _frame());
    }
  }

  void _changed() {
    if (!mounted) return;
    _pace();
    setState(() {});
  }

  @override
  void dispose() {
    ajan.removeListener(_changed);
    Dil.current.removeListener(_changed);
    AjanApprovals.instance
      ..shown -= 1
      ..removeListener(_changed);
    _slow?.cancel();
    _ticker.dispose();
    _clock.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _talk() => ajan.settings.on ? ajan.toggleTalk() : widget.onFull();

  String get _line {
    for (final l in ajan.voice.lines.reversed) {
      if (l.text.trim().isNotEmpty) return l.text.trim();
    }
    return ajan.voice.error ?? l('Yankı burada. Konuşmak için küreye dokunun.');
  }

  /// Whether there is anything to read beside the orb.
  bool get _hasWords =>
      AjanApprovals.instance.asking != null ||
      ajan.voice.active ||
      ajan.voice.error != null ||
      ajan.asking ||
      ajan.voice.lines.isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final mood = moodOf(ajan);
    final glow = switch (mood) {
      AjanMood.speaking => 1.0,
      AjanMood.listening => .75,
      AjanMood.working => .85,
      AjanMood.idle => .45,
    };
    const orb = 116.0;
    // Shown to the mouse over it, and to the keyboard inside it.
    final tools = _hover || _focused;
    final words = _hasWords || tools;
    return Material(
      type: MaterialType.transparency,
      child: DefaultTextStyle(
        style: const TextStyle(
          fontFamily: 'Inter',
          color: Color(0xFFE3F4FF),
          decoration: TextDecoration.none,
        ),
        child: MouseRegion(
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onFocusChange: (f) => setState(() => _focused = f),
            child: GestureDetector(
              onPanStart: (_) => windowManager.startDragging(),
              onDoubleTap: widget.onFull,
              child: SizedBox(
                width: YankiOrb.size.width,
                height: YankiOrb.size.height,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    // The words: a glass card that comes out from behind the orb.
                    Positioned(
                      left: orb * .62,
                      right: 6,
                      top: 18,
                      bottom: 18,
                      child: AnimatedSlide(
                        offset: words ? Offset.zero : const Offset(-.12, 0),
                        duration: const Duration(milliseconds: 420),
                        curve: Curves.easeOutCubic,
                        child: AnimatedOpacity(
                          opacity: words ? 1 : 0,
                          duration: const Duration(milliseconds: 320),
                          child: _card(),
                        ),
                      ),
                    ),
                    // The orb, glowing on its own.
                    Positioned(
                      left: 8,
                      top: (YankiOrb.size.height - orb) / 2,
                      width: orb,
                      height: orb,
                      child: Semantics(
                        button: true,
                        label: l('Yankı: {0}', [moodWord(ajan)]),
                        hint: ajan.settings.on
                            ? (ajan.voice.active
                                  ? l('Konuşmayı bitir')
                                  : l('Konuşmayı başlat'))
                            : l('Tam ekran'),
                        excludeSemantics: true,
                        onTap: _talk,
                        child: FocusableActionDetector(
                          focusNode: _focus,
                          autofocus: true,
                          mouseCursor: SystemMouseCursors.click,
                          onShowFocusHighlight: (v) =>
                              setState(() => _ring = v),
                          actions: {
                            ActivateIntent: CallbackAction<ActivateIntent>(
                              onInvoke: (_) {
                                _talk();
                                return null;
                              },
                            ),
                          },
                          child: GestureDetector(
                            onTap: _talk,
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 500),
                              curve: Curves.easeOutCubic,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                gradient: const RadialGradient(
                                  colors: [
                                    Color(0xFF0E2E78),
                                    Color(0xFF061331),
                                    Color(0xFF030919),
                                  ],
                                  stops: [0, .62, 1],
                                ),
                                // Brighter and thicker with the keyboard on it (not when
                                // it only holds focus under the mouse).
                                border: Border.all(
                                  color: const Color(0xFF3CDCFF).withValues(
                                    alpha: _ring ? .9 : .18 + glow * .35,
                                  ),
                                  width: _ring ? 2 : 1.2,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: const Color(0xFF2E6BFF)
                                        .withValues(alpha: .25 + glow * .35),
                                    blurRadius: 14 + glow * 14,
                                  ),
                                ],
                              ),
                              child: ClipOval(
                                child: RepaintBoundary(
                                  child: CustomPaint(
                                    painter: OrbPainter(_clock, _motion),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _card() => Container(
    padding: EdgeInsets.fromLTRB(116 * .46, 8, 8, 8),
    decoration: _cardLook,
    child: switch (AjanApprovals.instance.asking) {
      final ask? => _ask(ask),
      null => _words(),
    },
  );

  static const _cardLook = BoxDecoration(
    borderRadius: BorderRadius.all(Radius.circular(22)),
    gradient: LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [Color(0xE60A1A3E), Color(0xE6050C22)],
    ),
    border: Border.fromBorderSide(BorderSide(color: Color(0x333CDCFF))),
    boxShadow: [
      BoxShadow(color: Color(0x66000000), blurRadius: 18, offset: Offset(0, 6)),
    ],
  );

  /// An ask in the orb's card: what is to be done, and its three answers.
  /// "Evet" said aloud answers it too.
  Widget _ask(AjanApprovalAsk ask) {
    final a = AjanApprovals.instance;
    Widget button(
      String text,
      VoidCallback onTap, {
      bool main = false,
    }) => Padding(
      padding: const EdgeInsets.only(right: 6),
      child: SizedBox(
        height: 26,
        child: main
            ? FilledButton(
                onPressed: onTap,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  textStyle: const TextStyle(fontFamily: 'Inter', fontSize: 12),
                ),
                child: Text(text),
              )
            : OutlinedButton(
                onPressed: onTap,
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  textStyle: const TextStyle(fontFamily: 'Inter', fontSize: 12),
                ),
                child: Text(text),
              ),
      ),
    );
    return Semantics(
      container: true,
      liveRegion: true,
      label: l('Yankı onay istiyor: {0}', [ask.title]),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            ask.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
          // Whom and what: a yes to "SMS gönder" alone says neither.
          Tooltip(
            message: ask.detail,
            child: Text(
              ask.detail.replaceAll('\n', ' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11.5),
            ),
          ),
          Text(
            ajan.settings.onlyMe
                ? l('“Evet, onaylıyorum” deyin.')
                : l('“Evet” deyin ya da seçin.'),
            maxLines: 1,
            style: const TextStyle(fontSize: 11, color: Color(0xFF8FB4D8)),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              button(l('Onayla'), () => a.approve(ask), main: true),
              if (ask.canAllowAlways)
                button(l('Hep izin ver'), () => unawaited(a.allowAlways(ask))),
              button(l('Vazgeç'), () => a.cancel(ask)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _words() => Row(
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 250),
              child: Text(
                upper(moodWord(ajan)),
                key: ValueKey(moodWord(ajan)),
                style: const TextStyle(
                  fontFamily: 'JetBrainsMono',
                  fontSize: 10,
                  letterSpacing: 2,
                  fontWeight: FontWeight.w500,
                  color: Color(0xFF3CDCFF),
                ),
              ),
            ),
            const SizedBox(height: 5),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 300),
              transitionBuilder: (child, a) => FadeTransition(
                opacity: a,
                child: SlideTransition(
                  position: Tween(
                    begin: const Offset(0, .2),
                    end: Offset.zero,
                  ).animate(a),
                  child: child,
                ),
              ),
              child: Text(
                _line,
                key: ValueKey(
                  _line.length > 40 ? _line.substring(0, 40) : _line,
                ),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12.5,
                  height: 1.35,
                  fontWeight: FontWeight.w400,
                  color: Color(0xFFDCEBFA),
                ),
              ),
            ),
          ],
        ),
      ),
      // Hidden, they take no clicks: a click there reaches the card.
      IgnorePointer(
        ignoring: !(_hover || _focused),
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 200),
          opacity: _hover || _focused ? 1 : 0,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _icon(Icons.open_in_full_rounded, l('Tam ekran'), widget.onFull),
              _icon(
                Icons.close_rounded,
                l('Gizle (dinlemeye devam)'),
                widget.onClose,
              ),
            ],
          ),
        ),
      ),
    ],
  );

  Widget _icon(IconData icon, String tip, VoidCallback onTap) => Tooltip(
    message: tip,
    child: InkResponse(
      onTap: onTap,
      radius: 16,
      child: Padding(
        padding: const EdgeInsets.all(5),
        child: Icon(icon, size: 16, color: const Color(0xFF8DB4D6)),
      ),
    ),
  );
}

/// For tests: the orb's painter without a window.
@visibleForTesting
CustomPainter orbPainter(ValueListenable<double> clock, AjanMotion m) =>
    OrbPainter(clock, m);
