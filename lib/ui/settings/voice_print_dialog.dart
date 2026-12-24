import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_recorder/flutter_recorder.dart';

import '../../l10n/dil.dart';
import '../../services/voice/sentence_ear.dart';
import '../../services/voice/voice_print.dart';
import '../../services/voice/wake_word.dart';
import '../../services/voice/yanki_name.dart';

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
  /// The name as the person says it most, twice; long sentences for the
  /// voice; the short words an approval is given with.
  static List<String> get _sentences => [
    l('Merhaba {0}', [YankiName.current]),
    l('Bilgisayarın güncellemelerini denetler misin?'),
    l('Yarın sabah hava nasıl olacak, şemsiye alayım mı?'),
    l('Merhaba {0}', [YankiName.current]),
    l('Tarayıcıda haber sitesini aç, sonra sesi biraz kıs.'),
    l('Evet, onaylıyorum. Hayır, vazgeç.'),
    l('{0}, bugün ajandamda neler var?', [YankiName.current]),
  ];

  /// A sentence ends once this long is quiet after it.
  static const _quiet = Duration(milliseconds: 1000);

  /// Nothing said for this long: the sentence is asked for again.
  static const _patience = Duration(seconds: 9);

  int _at = -1;
  String? _error, _note;
  bool _working = false, _trying = false;

  /// What came of the trial after the teaching; null while there is none.
  SpeakerVerdict? _tried;
  double _level = 0;
  StreamSubscription<AudioDataContainer>? _in;
  final _ear = SentenceEar();

  @override
  void dispose() {
    unawaited(_close());
    super.dispose();
  }

  Future<void> _open() async {
    if (_in != null) return;
    _lent = true;
    await WakeWord.instance.lend();
    final recorder = Recorder.instance;
    await recorder.init(
      format: PCMFormat.s16le,
      sampleRate: VoicePrint.rate,
      channels: RecorderChannels.mono,
    );
    recorder.start();
    _in = recorder.uint8ListStream.listen((data) {
      final level = _ear.take(Uint8List.fromList(data.rawData));
      if (mounted) setState(() => _level = level);
    });
    recorder.startStreamingData();
  }

  Future<void> _close() async {
    final sub = _in;
    _in = null;
    if (sub == null) return _giveBack();
    await sub.cancel();
    try {
      final recorder = Recorder.instance;
      if (recorder.isDeviceInitialized()) {
        recorder.stopStreamingData();
        recorder.deinit();
      }
    } catch (_) {}
    await _giveBack();
  }

  /// The microphone back to the wake word, opened here or not.
  bool _lent = false;

  Future<void> _giveBack() async {
    if (!_lent) return;
    _lent = false;
    await WakeWord.instance.giveBack();
  }

  /// One sentence, asked for until it is heard.
  Future<Float32List> _hear() async {
    for (var i = 0; i < 3; i++) {
      final said = await _ear.sentence(quiet: _quiet, patience: _patience);
      if (said != null) return said;
      if (!mounted) break;
      setState(
        () => _note = l('Duyamadım; biraz daha yüksek sesle okur musunuz?'),
      );
    }
    throw Exception(
      l('Mikrofondan ses gelmiyor. Mikrofonu denetleyip yeniden deneyin.'),
    );
  }

  Future<void> _run() async {
    setState(() {
      _working = true;
      _error = _note = null;
      _tried = null;
    });
    try {
      // The model first: it may have to come down (28 MB) once.
      await VoicePrint.instance.embed(Float32List(VoicePrint.rate));
      await _open();
      final taken = <Float32List>[];
      for (var i = 0; i < _sentences.length; i++) {
        if (!mounted) return;
        setState(() => _at = i);
        taken.add(await _hear());
        if (mounted) setState(() => _note = null);
      }
      if (!mounted) return;
      setState(() => _at = _sentences.length);
      await VoicePrint.instance.teach(taken);
      await _try();
    } catch (e) {
      await _close();
      if (mounted) {
        setState(() {
          _error = '$e'.replaceFirst('Exception: ', '');
          _working = _trying = false;
          _at = -1;
        });
      }
    }
  }

  /// The wake phrase once more, judged as it will be from now on.
  Future<void> _try() async {
    if (!mounted) return;
    setState(() {
      _trying = true;
      _tried = null;
    });
    final verdict = await VoicePrint.instance.judge(await _hear());
    await _close();
    if (mounted) {
      setState(() {
        _tried = verdict;
        _note = null;
        _trying = _working = false;
      });
    }
  }

  Future<void> _tryAgain() async {
    setState(() => _working = true);
    try {
      await _open();
      await _try();
    } catch (e) {
      await _close();
      if (mounted) {
        setState(() {
          _error = '$e'.replaceFirst('Exception: ', '');
          _working = _trying = false;
        });
      }
    }
  }

  Widget _read(String text, String above) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(above, style: const TextStyle(fontSize: 12)),
      const SizedBox(height: 6),
      Semantics(
        liveRegion: true,
        child: Text(
          text,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
        ),
      ),
      const SizedBox(height: 12),
      LinearProgressIndicator(value: _level.clamp(0.0, 1.0)),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final sentences = _sentences;
    final done = _tried != null;
    return AlertDialog(
      title: Text(l('Sesimi tanıt')),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!done)
              Text(
                l(
                  'Başlayınca her cümle ekranda belirir; onu her zamanki '
                  'sesinizle, her zaman oturduğunuz yerden okuyun. Bitirince '
                  'kendiliğinden sıradakine geçer. Ses dosyası saklanmaz, '
                  'yalnız sesinizin izi bu bilgisayarda kalır.',
                ),
              ),
            const SizedBox(height: 16),
            if (_trying)
              _read(sentences.first, l('Deneyelim; bir kez daha söyleyin:'))
            else if (done)
              Text(switch (_tried!) {
                SpeakerVerdict.mine => l(
                  'Sizi tanıdım. Artık yalnız sizin sesinize cevap '
                  'verebilirim.',
                ),
                SpeakerVerdict.unsure => l(
                  'Sesinizi aldım ama bu denemede tam seçemedim. Bir daha '
                  'deneyin; olmazsa sessiz bir yerde yeniden tanıtın.',
                ),
                _ => l(
                  'Bu denemede sesinizi tanıyamadım. Sessiz bir yerde yeniden '
                  'tanıtın.',
                ),
              })
            else if (_at >= 0 && _at < sentences.length)
              _read(sentences[_at], l('{0} / {1}', [_at + 1, sentences.length]))
            else if (_at >= sentences.length)
              Text(l('Ses izi çıkarılıyor…'))
            else if (_working)
              ValueListenableBuilder(
                valueListenable: VoicePrint.instance.message,
                builder: (_, m, _) => Text(m.isEmpty ? l('Hazırlanıyor…') : m),
              ),
            if (_note != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  _note!,
                  style: const TextStyle(color: Color(0xFFFBBF24)),
                ),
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
      actions: done
          ? [
              TextButton(
                onPressed: () => unawaited(_run()),
                child: Text(l('Yeniden tanıt')),
              ),
              TextButton(
                onPressed: () => unawaited(_tryAgain()),
                child: Text(l('Bir daha dene')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(l('Bitti')),
              ),
            ]
          : [
              TextButton(
                onPressed: () =>
                    Navigator.pop(context, _trying && _error == null),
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
