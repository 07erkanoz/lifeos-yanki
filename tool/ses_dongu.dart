// The voice's way through WebRTC on this computer alone: the microphone
// sent to a second connection and played, at each loudness. Run in a sound
// server of its own (never the person's).
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SizedBox());
  try {
    final mic = await navigator.mediaDevices.getUserMedia({
      'audio': {
        'echoCancellation': false,
        'noiseSuppression': false,
        'autoGainControl': false,
      },
      'video': false,
    });
    final a = await createPeerConnection({'sdpSemantics': 'unified-plan'});
    final b = await createPeerConnection({'sdpSemantics': 'unified-plan'});
    a.onConnectionState = (c) => stdout.writeln('durum ${c.name}');
    MediaStreamTrack? out;
    b.onTrack = (t) => out = t.track;
    await a.addTrack(mic.getAudioTracks().first, mic);
    final o = await a.createOffer();
    await a.setLocalDescription(o);
    // Each side's addresses go within its description.
    await Future<void>.delayed(const Duration(seconds: 1));
    // A track of its own name at the far end, as a real one has.
    final far = (await a.getLocalDescription())!;
    far.sdp = far.sdp!.replaceAll(mic.getAudioTracks().first.id!, 'uzak');
    await b.setRemoteDescription(far);
    final r = await b.createAnswer();
    await b.setLocalDescription(r);
    await Future<void>.delayed(const Duration(seconds: 1));
    await a.setRemoteDescription((await b.getLocalDescription())!);
    await Future<void>.delayed(const Duration(seconds: 3));
    for (final v in [1.0, 2.0, 3.0]) {
      await Helper.setVolume(v, out!);
      // Muted and back, as another voice's turn does: the loudness stays.
      out!.enabled = false;
      out!.enabled = true;
      stdout.writeln('DÜZEY $v ${out!.id}');
      await stdout.flush();
      await Future<void>.delayed(const Duration(seconds: 6));
    }
  } catch (e) {
    stdout.writeln('HATA $e');
  }
  exit(0);
}
