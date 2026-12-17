/// Test d'intégration : le volume au-delà de 100 %, avec le vrai libmpv.
///
/// Retour du 17 décembre : le « 200 % » d'OMNIA sonnait comme 120 à 130 %
/// dans VLC, et le son grésillait dès 130 %. OMNIA suit désormais la loi de
/// VLC — (volume / 100)³, soit ×8 à 200 % — et un limiteur empêche la
/// saturation.
///
/// Ici, le moteur réel écrit dans un fichier ce qu'il ferait entendre (la
/// sortie « pcm » de mpv, en 16 bits), et l'on mesure deux choses : le gain
/// obtenu, et l'absence d'échantillons saturés — ceux qui touchent le
/// maximum numérique et font le grésillement.
///
/// Joué seulement quand `OMNIA_LIBMPV_TEST=1` : la CI le lance sous Linux et
/// sous Windows. Ailleurs, il est explicitement passé.
@Timeout(Duration(minutes: 3))
library;

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:omnia/core/controllers/av_controller.dart';
import 'package:omnia/core/controllers/media_controller.dart';
import 'package:omnia/core/models/media_file.dart';
import 'package:omnia/core/models/media_type.dart';
import 'package:omnia/core/models/playback_state.dart';
import 'package:omnia/core/models/playback_status.dart';
import 'package:path/path.dart' as p;

final bool _enabled = Platform.environment['OMNIA_LIBMPV_TEST'] == '1';

const int _rate = 22050;
const int _seconds = 2;

/// Puits d'état minimal : les contrôleurs ne possèdent pas l'état.
class _MemorySink implements PlaybackStateSink {
  PlaybackState _state = const PlaybackState();

  @override
  PlaybackState get state => _state;

  @override
  void update(PlaybackState Function(PlaybackState) reducer) {
    _state = reducer(_state);
  }
}

/// Un son pur de 440 Hz, d'amplitude [amplitude] (0 à 1), 16 bits mono.
Uint8List _sineWav(double amplitude) {
  const samples = _rate * _seconds;
  final data = ByteData(44 + samples * 2);
  void ascii(int offset, String text) {
    for (var i = 0; i < text.length; i++) {
      data.setUint8(offset + i, text.codeUnitAt(i));
    }
  }

  ascii(0, 'RIFF');
  data.setUint32(4, 36 + samples * 2, Endian.little);
  ascii(8, 'WAVE');
  ascii(12, 'fmt ');
  data.setUint32(16, 16, Endian.little);
  data.setUint16(20, 1, Endian.little); // PCM
  data.setUint16(22, 1, Endian.little); // mono
  data.setUint32(24, _rate, Endian.little);
  data.setUint32(28, _rate * 2, Endian.little);
  data.setUint16(32, 2, Endian.little);
  data.setUint16(34, 16, Endian.little);
  ascii(36, 'data');
  data.setUint32(40, samples * 2, Endian.little);
  for (var i = 0; i < samples; i++) {
    final value = (amplitude * 32767 * math.sin(2 * math.pi * 440 * i / _rate)).round();
    data.setInt16(44 + i * 2, value, Endian.little);
  }
  return data.buffer.asUint8List();
}

/// Ce que mpv a écrit.
typedef _Heard = ({double peak, int clipped, double seconds, String detail});

/// Le pic est mesuré au milieu du son, loin du début et de la fin ; les
/// échantillons saturés sont comptés sur tout le fichier.
_Heard _measure(File wav) {
  final bytes = wav.readAsBytesSync();
  final data = ByteData.sublistView(bytes);
  var offset = 12;
  var channels = 0;
  var bits = 0;
  var rate = 0;
  int? start;
  while (offset + 8 <= bytes.length) {
    final id = String.fromCharCodes(bytes.sublist(offset, offset + 4));
    final size = data.getUint32(offset + 4, Endian.little);
    if (id == 'fmt ') {
      channels = data.getUint16(offset + 10, Endian.little);
      rate = data.getUint32(offset + 12, Endian.little);
      bits = data.getUint16(offset + 22, Endian.little);
    }
    if (id == 'data') {
      // La taille annoncée peut rester provisoire : on lit jusqu'au bout.
      start = offset + 8;
      break;
    }
    offset += 8 + size + (size.isOdd ? 1 : 0);
  }
  final detail = '${bytes.length} octets, $channels voie(s), $bits bits, $rate Hz';
  if (start == null || bits != 16 || channels == 0 || rate == 0) {
    fail('Sortie de mpv illisible : $detail.');
  }
  final count = (bytes.length - start) ~/ 2;
  final frames = count ~/ channels;
  var peak = 0;
  var clipped = 0;
  for (var i = 0; i < count; i++) {
    final v = data.getInt16(start + i * 2, Endian.little).abs();
    if (v >= 32767) clipped++;
    final frame = i ~/ channels;
    if (frame > frames * 0.3 && frame < frames * 0.7 && v > peak) peak = v;
  }
  return (peak: peak / 32767, clipped: clipped, seconds: frames / rate, detail: detail);
}

Future<bool> _waitFor(bool Function() condition, {int seconds = 20}) async {
  for (var i = 0; i < seconds * 10; i++) {
    if (condition()) return true;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  return condition();
}

void main() {
  group(
    'Volume au-delà de 100 %, avec le vrai libmpv',
    skip: _enabled ? false : 'vérifié par la CI, avec libmpv',
    () {
      late Directory work;

      setUp(() {
        MediaKit.ensureInitialized();
        work = Directory.systemTemp.createTempSync('omnia_volume_');
      });

      tearDown(() {
        try {
          work.deleteSync(recursive: true);
        } on FileSystemException {
          // Nettoyé par le système.
        }
      });

      /// Joue un son d'amplitude [amplitude] au volume [volume] d'OMNIA, et
      /// rend ce que mpv a écrit.
      Future<_Heard> playAt(double volume, double amplitude) async {
        final source = File(p.join(work.path, 'son.wav'))..writeAsBytesSync(_sineWav(amplitude));
        final out = p.join(work.path, 'entendu.wav');
        final player = Player(
          configuration: const PlayerConfiguration(logLevel: MPVLogLevel.warn),
        );
        final native = player.platform! as NativePlayer;
        // La sortie « pcm » écrit ce que la carte son aurait reçu, en 16 bits :
        // c'est à ce passage que le son saturait.
        await native.setProperty('ao-pcm-file', out);
        await native.setProperty('ao-pcm-waveheader', 'yes');
        await native.setProperty('audio-format', 's16');
        await native.setProperty('ao', 'pcm');
        final controller = AvController(player: player, withVideoOutput: false);
        final sink = _MemorySink()..update((st) => st.copyWith(volume: volume));
        var chain = '';
        try {
          await controller.open(MediaFile(path: source.path, type: MediaType.audio), sink);
          await _waitFor(
            () => player.state.completed || sink.state.status == PlaybackStatus.ended,
          );
          chain = await native.getProperty('af');
        } finally {
          // Fermer le moteur referme le fichier écrit par mpv.
          await controller.dispose();
        }
        final file = File(out);
        if (!file.existsSync()) fail('mpv n’a rien écrit (chaîne audio : « $chain »).');
        final heard = _measure(file);
        expect(heard.seconds, greaterThan(_seconds * 0.8),
            reason: 'Le son n’a pas été joué jusqu’au bout : ${heard.detail}, chaîne « $chain ».');
        return heard;
      }

      test('à 200 %, un son faible est huit fois plus fort, comme dans VLC', () async {
        final heard = await playAt(200, 0.02);
        expect(heard.peak, closeTo(0.16, 0.16 * 0.05),
            reason: 'Attendu ×8 (+18 dB) : ${heard.detail}.');
        expect(heard.clipped, 0);
      });

      test('à 150 %, il est 3,4 fois plus fort', () async {
        final heard = await playAt(150, 0.02);
        expect(heard.peak, closeTo(0.0675, 0.0675 * 0.05),
            reason: 'Attendu ×3,375 : ${heard.detail}.');
      });

      test('à 200 %, un son déjà fort ne sature jamais', () async {
        // Sans limiteur, ×8 sur un son à 70 % coupait la moitié de chaque
        // onde au maximum numérique : le grésillement.
        final heard = await playAt(200, 0.7);
        expect(heard.clipped, 0, reason: 'Échantillons saturés : ${heard.detail}.');
        expect(heard.peak, lessThanOrEqualTo(0.9), reason: 'Le limiteur plafonne à −1 dB.');
        expect(heard.peak, greaterThan(0.75), reason: 'Le son doit rester fort.');
      });

      test('jusqu’à 100 %, le son n’est ni amplifié ni limité', () async {
        final heard = await playAt(80, 0.7);
        // Loi de VLC : 0,8³ = 0,512.
        expect(heard.peak, closeTo(0.7 * 0.512, 0.7 * 0.512 * 0.05), reason: heard.detail);
        expect(heard.clipped, 0);
      });
    },
  );
}
