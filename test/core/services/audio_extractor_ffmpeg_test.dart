// L'extraction du son sur de vraies vidéos, fabriquées par FFmpeg, et son
// résultat relu par ffprobe : le fichier créé ne contient que le son, avec
// exactement autant de paquets que la piste son d'origine.
//
// FFmpeg ne sert qu'ici, à vérifier : OMNIA ne s'en sert pas pour extraire.
// Sans lui, le groupe est sauté ; la CI Linux l'installe et le lance
// (étape « Son extrait de vraies vidéos »).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:omnia/core/services/audio_extractor.dart';
import 'package:path/path.dart' as p;

bool _has(String tool) {
  try {
    return Process.runSync(tool, ['-version']).exitCode == 0;
  } on ProcessException {
    return false;
  }
}

/// Lancé exprès par la CI Linux (OMNIA_FFMPEG_TEST=1), où FFmpeg est
/// installé avec les codecs voulus : ailleurs, une version d'FFmpeg sans
/// libopus ou libvpx ferait échouer le test pour une raison étrangère à OMNIA.
final bool _asked = Platform.environment['OMNIA_FFMPEG_TEST'] == '1';

/// Fabrique une vidéo de trois secondes : une mire et un son de 440 Hz.
File _make(Directory work, String name, List<String> codecs) {
  final out = p.join(work.path, name);
  final result = Process.runSync('ffmpeg', [
    '-v', 'error', '-y',
    '-f', 'lavfi', '-i', 'testsrc=duration=3:size=160x120:rate=10',
    '-f', 'lavfi', '-i', 'sine=frequency=440:duration=3',
    ...codecs,
    '-shortest',
    out,
  ]);
  if (result.exitCode != 0) fail('FFmpeg n’a pas fabriqué $name : ${result.stderr}');
  return File(out);
}

/// Les pistes de [file], et le nombre de paquets de son, lus par ffprobe.
({List<String> types, String audioCodec, int audioPackets, double duration}) _probe(File file) {
  final result = Process.runSync('ffprobe', [
    '-v', 'error',
    '-count_packets',
    '-show_entries', 'stream=codec_type,codec_name,nb_read_packets:format=duration',
    '-of', 'json',
    file.path,
  ]);
  if (result.exitCode != 0) fail('ffprobe ne lit pas ${p.basename(file.path)} : ${result.stderr}');
  final json = jsonDecode(result.stdout as String) as Map<String, Object?>;
  final streams = (json['streams'] as List).cast<Map<String, Object?>>();
  final audio = streams.firstWhere((s) => s['codec_type'] == 'audio');
  return (
    types: [for (final s in streams) s['codec_type'] as String],
    audioCodec: audio['codec_name'] as String,
    audioPackets: int.parse(audio['nb_read_packets'] as String),
    duration: double.parse((json['format'] as Map)['duration'] as String),
  );
}

void main() {
  late Directory work;
  setUp(() => work = Directory.systemTemp.createTempSync('omnia_son_reel_'));
  tearDown(() => work.deleteSync(recursive: true));

  group('Son extrait de vraies vidéos', skip: _asked ? false : 'vérifié par la CI Linux, avec FFmpeg', () {
    // Demandé mais impossible : c'est un échec, pas un test sauté — sans
    // quoi l'étape passerait au vert sans rien avoir vérifié.
    setUpAll(() {
      if (!_has('ffmpeg') || !_has('ffprobe')) fail('FFmpeg ou ffprobe manque sur cette machine.');
    });

    Future<void> check(String name, List<String> codecs, {required String extension}) async {
      final video = _make(work, name, codecs);
      final before = _probe(video);
      final original = video.readAsBytesSync();

      final audio = await extractAudio(video.path);

      expect(p.extension(audio.path), '.$extension');
      expect(video.readAsBytesSync(), original, reason: 'la vidéo d’origine est intacte');
      final after = _probe(audio);
      expect(after.types, ['audio'], reason: 'plus d’image, rien que le son');
      expect(after.audioCodec, before.audioCodec, reason: 'le son est recopié, pas réencodé');
      expect(after.audioPackets, before.audioPackets, reason: 'aucun paquet de son perdu');
      expect(after.duration, closeTo(3.0, 0.2));
    }

    test('MP4 (AAC), table à la fin', () async {
      await check('film.mp4', ['-c:v', 'mpeg4', '-c:a', 'aac'], extension: 'm4a');
    });

    test('MP4 (AAC), table en tête (« optimisé pour le web »)', () async {
      await check('web.mp4', ['-c:v', 'mpeg4', '-c:a', 'aac', '-movflags', '+faststart'], extension: 'm4a');
    });

    test('MOV (son brut PCM)', () async {
      await check('camera.mov', ['-c:v', 'mpeg4', '-c:a', 'pcm_s16le'], extension: 'mov');
    });

    test('MKV (FLAC)', () async {
      await check('concert.mkv', ['-c:v', 'mpeg4', '-c:a', 'flac'], extension: 'mka');
    });

    test('WebM (Opus)', () async {
      await check('clip.webm', ['-c:v', 'libvpx', '-c:a', 'libopus'], extension: 'mka');
    });
  });
}
