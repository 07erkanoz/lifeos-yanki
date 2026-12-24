import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:window_manager/window_manager.dart';

import '../../l10n/dil.dart';
import '../../services/desktop/global_shortcut.dart';
import '../../services/desktop/kwin_placement.dart';
import '../../services/voice/ajan_approval.dart';
import '../../services/voice/folio_ajan.dart';
import '../../services/voice/live_conversation.dart';
import '../../services/voice/yanki_name.dart';
import 'ajan_skins.dart';
import 'yanki_glass.dart';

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

/// Yankı made small: a drop of glass floating over the desktop, always on
/// top. Quiet, it is the orb alone; what is heard and said opens beside it
/// in one capsule and closes again by itself. A touch talks or stops, it is
/// dragged anywhere, and the arrow brings back the full screen.
///
/// Its window is as large as the capsule at its largest and never changes
/// size, which would make it jump; only the part that is drawn takes the
/// mouse ([GlobalShortcut.touchable]).
class YankiOrb extends StatefulWidget {
  const YankiOrb({
    super.key,
    required this.ajan,
    required this.onFull,
    required this.onClose,
  });
  final FolioAjan ajan;
  final VoidCallback onFull, onClose;

  static const size = Size(424, 184);

  /// From the orb's middle to its window's nearest edges
  /// ([KwinPlacement.middle]).
  static const _middle = 54.0;

  /// The orb's square with its glow; the capsule around it.
  static const _room = 84.0, _capsule = 76.0, _tall = 150.0;

  /// The capsule's edge from the window's.
  static const _edge = _middle - _capsule / 2;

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
  bool _hover = false, _ring = false, _down = false, _still = false;

  /// Something was just heard or said: the capsule is open until it has
  /// been read.
  bool _fresh = true;
  Timer? _read;
  String _seen = '';
  Rect? _touch;

  /// A frame of the calm orb this often: its slow breath reads the same,
  /// and the desktop is not woken sixty times a second for it.
  static const _idleStep = Duration(milliseconds: 50);

  static const _move = Duration(milliseconds: 380);

  FolioAjan get ajan => widget.ajan;

  @override
  void initState() {
    super.initState();
    ajan.addListener(_changed);
    Dil.current.addListener(_changed);
    KwinPlacement.corner.addListener(_changed);
    unawaited(
      GlassOrbPainter.load().then((_) {
        if (mounted) setState(() {});
      }),
    );
    _seen = _line;
    _readFor(const Duration(seconds: 5));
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

  void _readFor(Duration time) {
    _fresh = true;
    _read?.cancel();
    _read = Timer(time, () {
      if (mounted) setState(() => _fresh = false);
    });
  }

  void _changed() {
    if (!mounted) return;
    _pace();
    if (_line != _seen) {
      _seen = _line;
      // Long enough to read it: a long answer stays longer.
      _readFor(
        Duration(milliseconds: (4000 + _seen.length * 30).clamp(4000, 12000)),
      );
    }
    setState(() {});
  }

  @override
  void dispose() {
    // The mouse is given back by what comes next (main.dart): told from
    // here, it could arrive after a new orb's own area.
    ajan.removeListener(_changed);
    Dil.current.removeListener(_changed);
    KwinPlacement.corner.removeListener(_changed);
    AjanApprovals.instance
      ..shown -= 1
      ..removeListener(_changed);
    _read?.cancel();
    _slow?.cancel();
    _ticker.dispose();
    _clock.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _talk() => ajan.settings.on ? ajan.toggleTalk() : widget.onFull();

  /// By the mouse: the keyboard goes back to the window under the orb.
  void _tapped() {
    _talk();
    if (ajan.settings.on) unawaited(KwinPlacement.handBack());
  }

  String get _line {
    if (ajan.voice.error case final e?) return e;
    for (final l in ajan.voice.lines.reversed) {
      if (l.text.trim().isNotEmpty) return l.text.trim();
    }
    if (!ajan.settings.on) return l('Ses kapalı: Ayarlar › Ses');
    return l('{0} burada. Konuşmak için küreye dokunun.', [YankiName.current]);
  }

  bool get _open =>
      AjanApprovals.instance.asking != null ||
      ajan.voice.error != null ||
      ajan.asking ||
      ajan.voice.state == LiveState.speaking ||
      _fresh ||
      _hover ||
      _ring;

  /// The capsule in its window: round about the orb, or drawn out.
  Rect _shape(OrbCorner at, bool open, bool tall) {
    const edge = YankiOrb._edge;
    final w = open ? YankiOrb.size.width - edge * 2 : YankiOrb._capsule;
    final h = open && tall ? YankiOrb._tall : YankiOrb._capsule;
    return Rect.fromLTWH(
      at.right ? YankiOrb.size.width - edge - w : edge,
      at.low ? YankiOrb.size.height - edge - h : edge,
      w,
      h,
    );
  }

  @override
  Widget build(BuildContext context) {
    final at = KwinPlacement.corner.value;
    final ask = AjanApprovals.instance.asking;
    final open = _open, tall = ask != null;
    final shape = _shape(at, open, tall);
    if (shape != _touch) {
      _touch = shape;
      unawaited(GlobalShortcut.touchable(shape));
    }
    const room = YankiOrb._room, middle = YankiOrb._middle;
    final move = _still ? Duration.zero : _move;
    return Material(
      type: MaterialType.transparency,
      child: DefaultTextStyle(
        style: const TextStyle(
          fontFamily: 'Inter',
          color: Color(0xFFE8F1FC),
          decoration: TextDecoration.none,
        ),
        child: SizedBox.fromSize(
          size: YankiOrb.size,
          child: MouseRegion(
            onEnter: (_) => setState(() => _hover = true),
            onExit: (_) => setState(() => _hover = false),
            child: GestureDetector(
              onPanStart: (_) => windowManager.startDragging(),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  AnimatedPositioned.fromRect(
                    rect: shape,
                    duration: move,
                    curve: Curves.easeOutCubic,
                    child: _Capsule(
                      open: open,
                      tall: tall,
                      duration: move,
                      child: _inside(at, ask, open),
                    ),
                  ),
                  Positioned(
                    left: at.right ? null : middle - room / 2,
                    right: at.right ? middle - room / 2 : null,
                    top: at.low ? null : middle - room / 2,
                    bottom: at.low ? middle - room / 2 : null,
                    width: room,
                    height: room,
                    child: _orb(context, move),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _orb(BuildContext context, Duration move) {
    final sphere = GlassOrbPainter.sphereIn(YankiOrb._room);
    return Center(
      child: OverflowBox(
        maxWidth: YankiOrb._room,
        maxHeight: YankiOrb._room,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedScale(
                  scale: _down
                      ? .94
                      : _hover
                      ? 1.04
                      : 1,
                  duration: move == Duration.zero
                      ? move
                      : const Duration(milliseconds: 180),
                  curve: Curves.easeOut,
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: GlassOrbPainter(
                        _clock,
                        _motion,
                        pixel: 1 / MediaQuery.devicePixelRatioOf(context),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Semantics(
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
                mouseCursor: SystemMouseCursors.click,
                onShowFocusHighlight: (v) => setState(() => _ring = v),
                actions: {
                  ActivateIntent: CallbackAction<ActivateIntent>(
                    onInvoke: (_) {
                      _talk();
                      return null;
                    },
                  ),
                },
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (_) => setState(() => _down = true),
                  onTapCancel: () => setState(() => _down = false),
                  onTapUp: (_) => setState(() => _down = false),
                  onTap: _tapped,
                  child: Container(
                    width: sphere + 6,
                    height: sphere + 6,
                    // Only with the keyboard on it.
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: _ring
                          ? Border.all(color: const Color(0xFFBFEFFF), width: 2)
                          : null,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// What the capsule holds, laid out at its full width and shown through
  /// it as it opens: the words do not wrap again on the way.
  Widget _inside(OrbCorner at, AjanApprovalAsk? ask, bool open) {
    const past = YankiOrb._capsule + 6;
    final full = _shape(at, true, ask != null).size;
    return OverflowBox(
      alignment: Alignment(at.right ? 1 : -1, at.low ? 1 : -1),
      minWidth: full.width,
      maxWidth: full.width,
      minHeight: full.height,
      maxHeight: full.height,
      child: IgnorePointer(
        ignoring: !open,
        child: ExcludeSemantics(
          excluding: !open,
          child: AnimatedOpacity(
            opacity: open ? 1 : 0,
            duration: _still
                ? Duration.zero
                : Duration(milliseconds: open ? 320 : 140),
            curve: open ? const Interval(.35, 1) : Curves.linear,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                at.right ? 20 : past,
                10,
                at.right ? past : 14,
                10,
              ),
              child: ask == null ? _words() : _ask(ask),
            ),
          ),
        ),
      ),
    );
  }

  Color get _tone => switch (moodOf(ajan)) {
    AjanMood.idle => const Color(0xFF8FB4E6),
    AjanMood.listening => const Color(0xFF5FE3FF),
    AjanMood.speaking => const Color(0xFFA9B8FF),
    AjanMood.working => const Color(0xFFFFC56B),
  };

  Widget _words() => Row(
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Row(
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 300),
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: ajan.voice.error == null
                        ? _tone
                        : const Color(0xFFFF8A8A),
                  ),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    '${YankiName.current} · ${moodWord(ajan)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      color: Color(0xFF9DB2CE),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 3),
            // As it is said, its end is what is being said: the lines
            // before go up and out of sight.
            ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (r) => ui.Gradient.linear(
                r.topLeft,
                r.bottomLeft,
                [
                  _line.length > 72
                      ? const Color(0x55000000)
                      : const Color(0xFF000000),
                  const Color(0xFF000000),
                ],
                const [0, .5],
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 36),
                child: SingleChildScrollView(
                  reverse: true,
                  physics: const NeverScrollableScrollPhysics(),
                  child: Text(
                    _line,
                    style: const TextStyle(
                      fontSize: 13,
                      height: 18 / 13,
                      color: Color(0xFFF1F6FD),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(width: 6),
      _tools(),
    ],
  );

  /// Shown to the mouse over it, and to the keyboard inside it. Hidden,
  /// they take no clicks: a click there reaches the capsule.
  Widget _tools() {
    final shown = _hover || _ring;
    return IgnorePointer(
      ignoring: !shown,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 160),
        opacity: shown ? 1 : 0,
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
    );
  }

  /// An ask in the capsule: what is to be done, and its three answers.
  /// "Evet" said aloud answers it too.
  Widget _ask(AjanApprovalAsk ask) {
    final a = AjanApprovals.instance;
    Widget button(String text, VoidCallback onTap, {bool main = false}) =>
        Padding(
          padding: const EdgeInsets.only(right: 8),
          child: TextButton(
            onPressed: onTap,
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 30),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              backgroundColor: main
                  ? const Color(0xFF3D8BFF)
                  : const Color(0x1FFFFFFF),
              foregroundColor: const Color(0xFFFFFFFF),
              textStyle: const TextStyle(
                fontFamily: 'Inter',
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
              ),
            ),
            child: Text(text),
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
            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 3),
          // Whom and what: a yes to "SMS gönder" alone says neither.
          Tooltip(
            message: ask.detail,
            child: Text(
              ask.detail.replaceAll('\n', ' · '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12,
                height: 1.35,
                color: Color(0xFFCBD9EA),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            ajan.settings.onlyMe
                ? l('“Evet, onaylıyorum” deyin.')
                : l('“Evet” deyin ya da seçin.'),
            maxLines: 1,
            style: const TextStyle(fontSize: 11.5, color: Color(0xFF9DB2CE)),
          ),
          const SizedBox(height: 8),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              children: [
                button(l('Onayla'), () => a.approve(ask), main: true),
                if (ask.canAllowAlways)
                  button(
                    l('Hep izin ver'),
                    () => unawaited(a.allowAlways(ask)),
                  ),
                button(l('Vazgeç'), () => a.cancel(ask)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _icon(IconData icon, String tip, VoidCallback onTap) => Tooltip(
    message: tip,
    child: InkResponse(
      onTap: onTap,
      radius: 15,
      child: Padding(
        padding: const EdgeInsets.all(5),
        child: Icon(icon, size: 17, color: const Color(0xFFB9CBE2)),
      ),
    ),
  );
}

/// The dark glass the words are on; closed, nothing is left of it but the
/// orb.
class _Capsule extends StatelessWidget {
  const _Capsule({
    required this.open,
    required this.tall,
    required this.duration,
    required this.child,
  });
  final bool open, tall;
  final Duration duration;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedOpacity(
    opacity: open ? 1 : 0,
    duration: duration,
    curve: open ? const Interval(0, .4) : const Interval(.45, 1),
    child: AnimatedContainer(
      duration: duration,
      curve: Curves.easeOutCubic,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(tall ? 30 : YankiOrb._capsule / 2),
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xF21B2536), Color(0xF20E1522)],
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x59000000),
            blurRadius: 14,
            offset: Offset(0, 4),
          ),
        ],
      ),
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(tall ? 30 : YankiOrb._capsule / 2),
        border: Border.all(color: const Color(0x26FFFFFF)),
      ),
      child: child,
    ),
  );
}
