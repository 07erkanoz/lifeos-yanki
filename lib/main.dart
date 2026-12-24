import 'dart:async';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:window_manager/window_manager.dart';

import 'l10n/dil.dart';
import 'services/ai/ai_assistant.dart';
import 'services/desktop/desktop_instance.dart';
import 'services/desktop/global_shortcut.dart';
import 'services/desktop/kwin_placement.dart';
import 'services/desktop/yanki_tray.dart';
import 'services/mcp/mcp_client.dart';
import 'services/voice/ajan_bridge.dart';
import 'services/voice/ajan_approval.dart';
import 'services/voice/ajan_tools.dart';
import 'services/voice/ajan_voice.dart' show stopWordHeard;
import 'services/voice/folio_ajan.dart';
import 'services/voice/speaker_guard.dart';
import 'services/voice/voice_print.dart';
import 'services/voice/wake_word.dart';
import 'services/voice/yanki_name.dart';
import 'ui/desktop/ajan_float.dart' show ajanFloatOpen;
import 'ui/desktop/jarvis_view.dart';
import 'ui/desktop/yanki_figures.dart';
import 'ui/desktop/yanki_glass.dart';
import 'ui/desktop/yanki_orb.dart';
import 'ui/settings/yanki_settings.dart';
import 'ui/theme/app_theme.dart';
import 'ui/theme/theme_controller.dart';

/// LifeOS Yankı: LifeOS's voice assistant, a program of its own (once
/// Folio Ajan, inside LifeOS Folio). Its own window (the full screen, or
/// the small voice window while a conversation goes on beside other
/// work), its own microphone (the wake word) and its own lock. Started with
/// `--arka` it shows nothing and listens.
Future<void> main(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  await runAjanApp(arguments);
}

Future<void> runAjanApp(List<String> arguments) async {
  DesktopInstance? instance;
  try {
    instance = await DesktopInstance.acquire(
      arguments,
      directory: await AjanBridge.folder(),
    );
  } on StateError {
    DesktopInstance.tellStuck(
      l('LifeOS Yankı açık görünüyor ama yanıt vermiyor.'),
    );
    exit(1);
  }
  if (instance == null) exit(0);
  // Asked of a Yankı that is not running: nothing to end or to read again
  // (19.12.2026 review: `--kapan` opened the full screen).
  // The lock goes with the process; closing the instance would wait on a
  // request stream nobody listened to.
  if (arguments.contains(AjanBridge.quit) ||
      arguments.contains(AjanBridge.settings)) {
    exit(0);
  }
  await windowManager.ensureInitialized();
  await windowManager.setTitleBarStyle(
    TitleBarStyle.hidden,
    windowButtonVisibility: false,
  );
  await windowManager.setTitle('LifeOS Yankı');
  await windowManager.setMinimumSize(AjanApp.compactSize);
  await AiSettings.load();
  await VoicePrint.instance.load();
  await DotFieldBackdrop.load();
  await GlassOrbPainter.load();
  await AjanBridge.setShown(false);
  runApp(
    AjanApp(
      instance: instance,
      hidden:
          arguments.contains(AjanBridge.background) ||
          arguments.contains(AjanBridge.settingsWindow),
      settingsFirst: arguments.contains(AjanBridge.settingsWindow),
      token: AjanApp.tokenOf(arguments),
    ),
  );
}

enum _Mode { hidden, full, compact, settings }

class AjanApp extends StatefulWidget {
  const AjanApp({
    super.key,
    required this.instance,
    this.hidden = false,
    this.settingsFirst = false,
    this.token,
  });

  /// Started for the settings window (`--ayarlar`).
  final bool settingsFirst;

  final DesktopInstance instance;

  /// Started with no window ([AjanBridge.background]).
  final bool hidden;
  final String? token;

  /// The small voice window's size before it fits its card.
  static const compactSize = Size(320, 180);

  static String? tokenOf(List<String> args) {
    for (final a in args) {
      if (a.startsWith(AjanBridge.tokenPrefix)) {
        return a.substring(AjanBridge.tokenPrefix.length);
      }
    }
    return null;
  }

  @override
  State<AjanApp> createState() => _AjanAppState();
}

class _AjanAppState extends State<AjanApp> with WindowListener {
  final appearance = ThemeController();
  final _card = GlobalKey();
  late final StreamSubscription<List<String>> _requests;
  var _mode = _Mode.hidden;
  bool _switching = false;

  FolioAjan get ajan => FolioAjan.instance;

  late final _tray = YankiTray(
    onOpen: () => unawaited(_full(null)),
    onFloat: () => unawaited(_compact()),
    onSettings: () => unawaited(_settingsWindow()),
    onWake: (on) => unawaited(
      ajan.saveSettings(
        ajan.settings.copyWith(on: on || ajan.settings.on, wake: on),
      ),
    ),
    onQuit: () => unawaited(_quit()),
  );

  @override
  void initState() {
    super.initState();
    appearance.load();
    // Started at login with no window (--arka): with the wake word off
    // there is nothing to listen for, and Yankı ends.
    unawaited(() async {
      await ajan.loadVoiceSettings();
      Dil.set(ajan.settings.language);
      await _followTray();
      if (widget.hidden && _mode == _Mode.hidden && !_stays) await _quit();
    }());
    FolioAjan.beforeVoice = WakeWord.instance.pause;
    AjanToolHost.beforeDesktop = _toDesktop;
    WakeWord.instance.onWake = _woken;
    ajan.addListener(_followWake);
    AiSettings.on.addListener(_followWake);
    ajanFloatOpen.addListener(_floatChanged);
    stopWordHeard.addListener(_stopWord);
    windowManager.addListener(this);
    windowManager.setPreventClose(true);
    _requests = widget.instance.requests.listen(_heard);
    if (widget.settingsFirst) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(_settingsWindow(widget.token)),
      );
    } else if (!widget.hidden) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(_full(widget.token)),
      );
    }
  }

  bool get _wantWake =>
      ajan.available && ajan.settings.on && ajan.settings.wake;

  /// Kept running with no window: listening for the wake word, or in the
  /// tray.
  bool get _stays => _wantWake || (ajan.settings.tray && _tray.shown);

  Future<void> _followTray() async {
    if (ajan.settings.tray) {
      await _tray.show(wake: _wantWake);
    } else {
      await _tray.hide();
    }
  }

  /// "Kapan", "görüşürüz": the window goes too, when the person wants,
  /// once "Konuşma kapatıldı" has been seen.
  void _stopWord() {
    if (!ajan.settings.voiceClose || _mode == _Mode.hidden) return;
    Timer(const Duration(milliseconds: 900), () {
      if (!ajan.voice.active) unawaited(_hide());
    });
  }

  void _followWake() {
    Dil.set(ajan.settings.language);
    unawaited(_followTray());
    final wake = WakeWord.instance;
    wake.name = YankiName.current;
    wake.onlyMe = ajan.settings.onlyMe;
    wake.keepHeard = ajan.settings.heardLog;
    SpeakerGuard.instance.wanted = ajan.settings.onlyMe;
    if (!_wantWake) {
      if (wake.on) unawaited(wake.stop());
      return;
    }
    if (ajan.voiceStarting || ajan.voice.active) return;
    if (!wake.on || wake.state.value == WakeState.paused) {
      unawaited(wake.start());
    }
  }

  /// "Merhaba Yankı": from nothing, as Settings › Görünüm › Seslenince says (the
  /// orb, no window at all, or the full screen); in a window already, the
  /// conversation.
  Future<void> _woken() async {
    if (_mode == _Mode.hidden) {
      switch (ajan.settings.opening) {
        case 'tam':
          return _full(null);
        case 'kure':
          await _compact();
      }
      // The orb and no window start the conversation themselves; the full
      // screen does it when it opens (JarvisView).
      return ajan.enterJarvis();
    }
    if (!ajan.voice.active) await ajan.startVoice(handsFree: true);
  }

  void _heard(List<String> args) {
    if (args.contains(AjanBridge.settings)) {
      unawaited(_settingsChanged());
      return;
    }
    if (args.contains(AjanBridge.quit)) {
      unawaited(_quit());
      return;
    }
    if (args.contains(AjanBridge.background)) return;
    if (args.contains(AjanBridge.settingsWindow)) {
      unawaited(_settingsWindow(AjanApp.tokenOf(args)));
      return;
    }
    unawaited(_full(AjanApp.tokenOf(args)));
  }

  /// The voice's settings changed: read again; with no window and
  /// nothing to listen for, Yankı has nothing to do.
  Future<void> _settingsChanged() async {
    await AiSettings.reload();
    await ajan.loadSettings(quick: true);
    _followWake();
    await _followTray();
    if (_mode == _Mode.hidden && !_stays) await _quit();
  }

  Future<void> _full(String? token) async {
    if (_switching) return;
    _switching = true;
    try {
      final from = _mode;
      setState(() => _mode = _Mode.full);
      ajanFloatOpen.value = false;
      unawaited(KwinPlacement.orb(false));
      await windowManager.setAlwaysOnTop(false);
      await windowManager.setSkipTaskbar(false);
      if (from == _Mode.hidden) {
        // The screen's size before it is shown, full screen once it is (a
        // hidden window's is not changed on Wayland): never small first.
        final display = PlatformDispatcher.instance.displays.first;
        await windowManager.setBounds(
          Offset.zero & (display.size / display.devicePixelRatio),
        );
      }
      // Put behind ([_background]): back from the taskbar.
      if (await windowManager.isMinimized()) await windowManager.restore();
      await windowManager.show();
      await windowManager.setFullScreen(true);
      try {
        await GlobalShortcut.channel.invokeMethod('activate', token ?? '');
      } catch (_) {}
      await windowManager.focus();
      if (from == _Mode.hidden) await AjanBridge.setShown(true);
    } finally {
      _switching = false;
    }
  }

  /// Out of the way, still at hand: the floating orb over the desktop,
  /// always on top; the conversation goes on in it.
  Future<void> _background() => _compact();

  /// Yankı is about to work on the desktop: its full screen makes itself
  /// small, as it would cover what is opened and clicked (24.12.2026), and
  /// the keyboard is the desktop's.
  Future<void> _toDesktop() async {
    if (!ajan.settings.shrink) return;
    try {
      if (_mode == _Mode.full) {
        await _compact(handBack: true).timeout(const Duration(seconds: 3));
        // The full screen is off the picture before it is looked at.
        await Future<void>.delayed(const Duration(milliseconds: 250));
      } else if (_mode == _Mode.compact && await windowManager.isFocused()) {
        await KwinPlacement.handBack().timeout(const Duration(seconds: 1));
      }
    } catch (_) {}
  }

  /// The floating orb.
  Future<void> _compact({bool handBack = false}) async {
    if (_switching || _mode == _Mode.compact) return;
    _switching = true;
    try {
      final from = _mode;
      // The settings laid over the full screen would stay over the orb.
      if (_inSettings) _navigator.currentState?.popUntil((r) => r.isFirst);
      setState(() => _mode = _Mode.compact);
      ajanFloatOpen.value = true;
      if (await windowManager.isFullScreen()) {
        await windowManager.setFullScreen(false);
        for (var i = 0; i < 20 && await windowManager.isFullScreen(); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      }
      await windowManager.setSize(YankiOrb.size);
      // Top right, where it is out of the way (X11; Wayland places it).
      final display = PlatformDispatcher.instance.displays.first;
      final screen = display.size / display.devicePixelRatio;
      await windowManager.setPosition(
        Offset(screen.width - YankiOrb.size.width - 24, 48),
      );
      await windowManager.setAlwaysOnTop(true);
      await windowManager.setSkipTaskbar(true);
      if (from == _Mode.hidden || from == _Mode.settings) {
        await windowManager.show();
        await AjanBridge.setShown(true);
      }
      // Wayland: what GTK cannot ask of KWin (above others, out of the
      // task manager, top right), a KWin script does.
      final placed = KwinPlacement.orb(true, handBack: handBack);
      handBack ? await placed : unawaited(placed);
    } finally {
      _switching = false;
    }
  }

  /// Settings in a window of their own, not the full screen (19.12.2026:
  /// "ayarlardan tam ekran olmadan da çalışabilmeli"); closing it goes back
  /// to where Yankı was.
  _Mode _beforeSettings = _Mode.hidden;

  Future<void> _settingsWindow([String? token]) async {
    if (_switching) return;
    if (_mode == _Mode.full) return _openSettings();
    if (_mode == _Mode.settings) {
      await windowManager.focus();
      return;
    }
    _switching = true;
    try {
      _beforeSettings = _mode;
      setState(() => _mode = _Mode.settings);
      ajanFloatOpen.value = false;
      unawaited(KwinPlacement.orb(false));
      await windowManager.setAlwaysOnTop(false);
      await windowManager.setSkipTaskbar(false);
      await windowManager.setSize(const Size(980, 760));
      await windowManager.center();
      await windowManager.show();
      try {
        await GlobalShortcut.channel.invokeMethod('activate', token ?? '');
      } catch (_) {}
      await windowManager.focus();
      await AjanBridge.setShown(true);
    } finally {
      _switching = false;
    }
  }

  Future<void> _settingsClosed() async {
    await _settingsChanged();
    if (_mode != _Mode.settings) return;
    switch (_beforeSettings) {
      case _Mode.compact:
        // _compact returns early for its own mode only.
        _mode = _Mode.hidden;
        await _compact();
      case _Mode.full:
        await _full(null);
      default:
        await _hide();
    }
  }

  void _floatChanged() {
    if (!ajanFloatOpen.value && _mode == _Mode.compact) unawaited(_hide());
  }

  /// No window; the conversation ends with it. Listening for "Ajan açıl"
  /// goes on, or the program ends when it is not wanted.
  /// [work], but never longer than [most]: closing must not wait on a
  /// voice or a microphone that does not answer.
  static Future<void> _brief(
    Future<void> Function() work, [
    Duration most = const Duration(seconds: 2),
  ]) async {
    try {
      await work().timeout(most);
    } catch (_) {}
  }

  /// No window; the conversation ends with it. The window goes first, at
  /// once; what is let go of after it is given a moment each. Listening
  /// for the wake word goes on, or the program ends when it is not wanted.
  Future<void> _hide() async {
    if (_mode == _Mode.hidden) return;
    setState(() => _mode = _Mode.hidden);
    ajanFloatOpen.value = false;
    unawaited(KwinPlacement.orb(false));
    AjanApprovals.instance.cancel();
    await _brief(windowManager.hide);
    await _brief(() => windowManager.setAlwaysOnTop(false));
    await _brief(() => windowManager.setSkipTaskbar(false));
    await _brief(() async {
      if (await windowManager.isFullScreen()) {
        await windowManager.setFullScreen(false);
      }
    });
    await _brief(() => AjanBridge.setShown(false));
    if (ajan.voice.active) {
      await _brief(ajan.voice.stop, const Duration(seconds: 3));
    }
    if (!_stays) return _quit();
    _followWake();
  }

  /// The program ends, whatever does not let go: four seconds at most.
  Future<void> _quit() async {
    Timer(const Duration(seconds: 4), () => exit(0));
    await _brief(windowManager.hide);
    await _brief(() => AjanBridge.setShown(false));
    if (ajan.voice.active) await _brief(ajan.voice.stop);
    await _brief(WakeWord.instance.stop);
    await _brief(_tray.hide);
    McpClient.endAll();
    await _brief(widget.instance.close);
    exit(0);
  }

  final _navigator = GlobalKey<NavigatorState>();

  bool _inSettings = false;

  Future<void> _openSettings() async {
    final nav = _navigator.currentState;
    if (nav == null || _inSettings) return;
    _inSettings = true;
    try {
      await nav.push(
        MaterialPageRoute<void>(builder: (_) => YankiSettingsPage(ajan: ajan)),
      );
    } finally {
      _inSettings = false;
    }
    await _settingsChanged();
  }

  @override
  void onWindowClose() =>
      unawaited(_mode == _Mode.settings ? _settingsClosed() : _hide());

  @override
  void dispose() {
    _requests.cancel();
    ajan.removeListener(_followWake);
    AiSettings.on.removeListener(_followWake);
    ajanFloatOpen.removeListener(_floatChanged);
    stopWordHeard.removeListener(_stopWord);
    windowManager.removeListener(this);
    appearance.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([appearance, Dil.current]),
    builder: (context, _) => MaterialApp(
      title: 'LifeOS Yankı',
      navigatorKey: _navigator,
      debugShowCheckedModeBanner: false,
      color: Colors.transparent,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: appearance.mode,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('tr', 'TR'), Locale('en', 'US')],
      locale: Dil.en ? const Locale('en', 'US') : const Locale('tr', 'TR'),
      home: switch (_mode) {
        _Mode.hidden => const SizedBox.shrink(),
        _Mode.full => JarvisView(
          ajan: ajan,
          onMinimize: () => unawaited(_background()),
          onSettings: () => unawaited(_openSettings()),
          onClose: () => unawaited(_hide()),
        ),
        _Mode.settings => YankiSettingsPage(
          ajan: ajan,
          onClose: () => unawaited(_settingsClosed()),
        ),
        _Mode.compact => Align(
          alignment: Alignment.topLeft,
          child: YankiOrb(
            key: _card,
            ajan: ajan,
            onFull: () => unawaited(_full(null)),
            onClose: () => unawaited(_hide()),
          ),
        ),
      },
    ),
  );
}
