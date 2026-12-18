import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_recorder/flutter_recorder.dart';

import '../../l10n/dil.dart';
import '../../services/voice/voice_print.dart';
import '../../services/voice/wake_word.dart';

/// "Sesimi tanıt": the person reads a few sentences, one after another;
/// their voice print is made of them ([VoicePrint.teach]). The microphone
/// is the wake word's meanwhile, given back after.
class VoicePrintDialog extends StatefulWidget {
  const VoicePrintDialog({super.key});

  static Future<bool?> show(BuildContext context) => showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const VoicePrintDialog(),
  );

  @override
  State<VoicePrintDialog> createState() => _VoicePrintDialogState();
}

class _VoicePrintDialogState extends State<VoicePrintDialog> {
  static List<String> get _sentences => [
    l('Merhaba Yankı, bugün ajandamda neler var?'),
    l('Bilgisayarın güncellemelerini denetler misin?'),
    l('Yarın sabah hava nasıl olacak, şemsiye alayım mı?'),
    l('Evet, onaylıyorum. Hayır, vazgeç.'),
  ];

  /// How long each sentence is listened to.
  static const _each = Duration(milliseconds: 4500);

  int _at = -1;
  String? _error;
  bool _working = false;
  double _level = 0;
  final _taken = <Float32List>[];
  StreamSubscription<AudioDataContainer>? _in;
  RecentSound? _sound;
  bool _wakeWasOn = false;

  @override
  void dispose() {
    unawaited(_close());
    super.dispose();
  }

  Future<void> _open() async {
    _wakeWasOn = WakeWord.instance.state.value == WakeState.listening;
    await WakeWord.instance.pause();
    final recorder = Recorder.instance;
    await recorder.init(
      format: PCMFormat.s16le,
      sampleRate: VoicePrint.rate,
      channels: RecorderChannels.mono,
    );
    recorder.start();
    _in = recorder.uint8ListStream.listen((data) {
      final pcm = Uint8List.fromList(data.rawData);
      _sound?.addPcm(pcm);
      var peak = 0;
      final b = ByteData.sublistView(pcm);
      for (var i = 0; i + 1 < pcm.length; i += 2) {
        final v = b.getInt16(i, Endian.little).abs();
        if (v > peak) peak = v;
      }
      if (mounted) setState(() => _level = peak / 32768);
    });
    recorder.startStreamingData();
  }

  Future<void> _close() async {
    final sub = _in;
    _in = null;
    if (sub == null) return;
    await sub.cancel();
    try {
      final recorder = Recorder.instance;
      if (recorder.isDeviceInitialized()) {
        recorder.stopStreamingData();
        recorder.deinit();
      }
    } catch (_) {}
    if (_wakeWasOn) await WakeWord.instance.resume();
  }

  Future<void> _run() async {
    setState(() {
      _working = true;
      _error = null;
      _taken.clear();
    });
    try {
      // The model first: it may have to come down (28 MB) once.
      await VoicePrint.instance.embed(Float32List(VoicePrint.rate));
      await _open();
      for (var i = 0; i < _sentences.length; i++) {
        if (!mounted) return;
        setState(() => _at = i);
        _sound = RecentSound(keep: _each);
        await Future<void>.delayed(_each);
        _taken.add(_sound!.last(_each));
      }
      await _close();
      if (!mounted) return;
      setState(() => _at = _sentences.length);
      await VoicePrint.instance.teach(_taken);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      await _close();
      if (mounted) {
        setState(() {
          _error = '$e'.replaceFirst('Exception: ', '');
          _working = false;
          _at = -1;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final sentences = _sentences;
    return AlertDialog(
      title: Text(l('Sesimi tanıt')),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l(
                'Başlayınca her cümle ekranda belirir; onu her zamanki '
                'sesinizle okuyun. Ses dosyası saklanmaz, yalnız sesinizin '
                'izi bu bilgisayarda kalır.',
              ),
            ),
            const SizedBox(height: 16),
            if (_at >= 0 && _at < sentences.length) ...[
              Text(
                l('{0} / {1}', [_at + 1, sentences.length]),
                style: const TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 6),
              Semantics(
                liveRegion: true,
                child: Text(
                  sentences[_at],
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              LinearProgressIndicator(value: _level.clamp(0.0, 1.0)),
            ] else if (_at >= sentences.length)
              Text(l('Ses izi çıkarılıyor…'))
            else if (_working)
              ValueListenableBuilder(
                valueListenable: VoicePrint.instance.message,
                builder: (_, m, _) => Text(m.isEmpty ? l('Hazırlanıyor…') : m),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  _error!,
                  style: const TextStyle(color: Color(0xFFF87171)),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(l('Vazgeç')),
        ),
        FilledButton(
          onPressed: _working ? null : () => unawaited(_run()),
          child: Text(_error == null ? l('Başla') : l('Yeniden dene')),
        ),
      ],
    );
  }
}
