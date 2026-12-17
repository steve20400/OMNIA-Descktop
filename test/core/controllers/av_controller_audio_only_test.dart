/// Test d'intégration : « Écouter sans l'image » avec le vrai libmpv.
///
/// Le moteur réel lit une vraie vidéo — une mire et un son, fabriqués par
/// FFmpeg. On y coupe l'image, et l'on exige que la piste vidéo ne soit plus
/// décodée pendant que le son continue ; puis que l'image revienne là où en
/// était le son, et non au début. Les tests de l'interface ne voient que
/// l'état ; celui-ci regarde ce que fait vraiment le moteur.
///
/// Joué seulement quand `OMNIA_LIBMPV_TEST=1` et `OMNIA_FFMPEG_TEST=1` : la
/// CI Linux a les deux. Demandé mais impossible — FFmpeg absent —, il échoue
/// au lieu d'être sauté, pour qu'une étape verte ait vraiment vérifié.
@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:omnia/core/commands/player_command.dart';
import 'package:omnia/core/controllers/av_controller.dart';
import 'package:omnia/core/controllers/media_controller.dart';
import 'package:omnia/core/models/media_file.dart';
import 'package:omnia/core/models/media_type.dart';
import 'package:omnia/core/models/playback_state.dart';
import 'package:path/path.dart' as p;

final bool _asked = Platform.environment['OMNIA_LIBMPV_TEST'] == '1' &&
    Platform.environment['OMNIA_FFMPEG_TEST'] == '1';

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

bool _has(String tool) {
  try {
    return Process.runSync(tool, ['-version']).exitCode == 0;
  } on ProcessException {
    return false;
  }
}

/// Fabrique [name] avec FFmpeg : [seconds] secondes de mire et de son à
/// 440 Hz, ou de son seul.
File _make(Directory dir, String name, {int seconds = 12, bool picture = true}) {
  final out = p.join(dir.path, name);
  final result = Process.runSync('ffmpeg', [
    '-hide_banner', '-loglevel', 'error', '-y',
    if (picture) ...['-f', 'lavfi', '-i', 'testsrc=duration=$seconds:size=160x120:rate=10'],
    '-f', 'lavfi', '-i', 'sine=frequency=440:duration=$seconds',
    if (picture) ...['-c:v', 'mpeg4'],
    '-c:a', 'flac',
    '-shortest',
    out,
  ]);
  if (result.exitCode != 0) fail('FFmpeg n’a pas fabriqué $name : ${result.stderr}');
  return File(out);
}

/// Attend que [condition] soit vraie ; sinon échoue en disant où l'on en
/// est, au moment de l'échec.
Future<void> _waitFor(bool Function() condition, String Function() reason,
    {int seconds = 20}) async {
  for (var i = 0; i < seconds * 10; i++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  fail(reason());
}

void main() {
  group(
    'Écouter une vidéo sans l’image, avec le vrai libmpv',
    skip: _asked ? false : 'vérifié par la CI Linux, avec libmpv et FFmpeg',
    () {
      late Directory work;
      late NativePlayer native;
      late AvController controller;
      late _MemorySink sink;

      setUpAll(() {
        if (!_has('ffmpeg')) fail('FFmpeg manque sur cette machine.');
      });

      setUp(() async {
        MediaKit.ensureInitialized();
        work = Directory.systemTemp.createTempSync('omnia_son_seul_');
        final player = Player(
          configuration: const PlayerConfiguration(libass: true, logLevel: MPVLogLevel.warn),
        );
        native = player.platform! as NativePlayer;
        // Ni carte son ni écran sur la CI : des sorties nulles, qui suivent le
        // temps réel. Sans surface vidéo, media_kit coupe lui-même la piste
        // vidéo : on la rallume, comme le fait la surface de l'application.
        await native.setProperty('ao', 'null');
        await native.setProperty('vo', 'null');
        await native.setProperty('vid', 'auto');
        controller = AvController(player: player, withVideoOutput: false);
        sink = _MemorySink();
      });

      tearDown(() async {
        await controller.dispose();
        try {
          work.deleteSync(recursive: true);
        } on FileSystemException {
          // Nettoyé par le système.
        }
      });

      String where() => '${sink.state.status.name}, position ${sink.state.position}'
          ' (${sink.state.error ?? 'sans erreur'})';

      Future<void> play(File file, MediaType type) async {
        await controller.open(MediaFile(path: file.path, type: type), sink);
        await _waitFor(
          () => sink.state.isPlaying && sink.state.position > const Duration(milliseconds: 500),
          () => 'libmpv n’a pas lu ${p.basename(file.path)} : ${where()}.',
        );
      }

      Future<void> reach(Duration target, String what) => _waitFor(
            () => sink.state.position >= target,
            () => '$what : la lecture n’atteint pas $target — ${where()}.',
          );

      test('l’image s’éteint, le son continue, puis l’image revient au même endroit', () async {
        await play(_make(work, 'film.mkv'), MediaType.video);
        expect(await native.getProperty('vid'), isNot('no'),
            reason: 'La vidéo doit d’abord se lire avec son image.');

        expect(await controller.handle(const ToggleAudioOnly()), isTrue);
        expect(sink.state.audioOnly, isTrue);
        expect(sink.state.showsVideo, isFalse);
        expect(sink.state.hasVideo, isTrue,
            reason: 'Le fichier garde sa vidéo : seule l’image est éteinte.');
        expect(await native.getProperty('vid'), 'no',
            reason: 'La piste vidéo ne doit plus être décodée du tout.');
        expect(await native.getProperty('aid'), isNot('no'), reason: 'Le son reste choisi.');

        // Le son continue sans l'image, au rythme normal.
        await reach(const Duration(seconds: 4), 'Sans l’image');
        expect(sink.state.isPlaying, isTrue);

        expect(await controller.handle(const ToggleAudioOnly()), isTrue);
        expect(sink.state.audioOnly, isFalse);
        expect(await native.getProperty('vid'), isNot('no'));
        // L'image revient là où en était le son — au plus à l'image clé
        // d'avant —, et non au début.
        await Future<void>.delayed(const Duration(milliseconds: 600));
        expect(sink.state.position, greaterThan(const Duration(seconds: 2)),
            reason: 'L’image doit revenir où en était le son : ${where()}.');
        await reach(const Duration(seconds: 6), 'Image rallumée');
        expect(sink.state.isPlaying, isTrue);
      });

      test('la vidéo suivante de la liste démarre aussi sans l’image', () async {
        await play(_make(work, 'premier.mkv'), MediaType.video);
        expect(await controller.handle(const ToggleAudioOnly()), isTrue);

        await play(_make(work, 'second.mkv', seconds: 8), MediaType.video);
        expect(sink.state.audioOnly, isTrue);
        expect(await native.getProperty('vid'), 'no');
        await reach(const Duration(seconds: 2), 'Fichier suivant, sans l’image');
      });

      test('fermer le lecteur rend l’image à la vidéo suivante', () async {
        await play(_make(work, 'film.mkv'), MediaType.video);
        expect(await controller.handle(const ToggleAudioOnly()), isTrue);
        await controller.close();
        expect(sink.state.audioOnly, isFalse);

        await play(_make(work, 'autre.mkv', seconds: 8), MediaType.video);
        expect(sink.state.audioOnly, isFalse);
        expect(await native.getProperty('vid'), isNot('no'));
      });

      test('un son n’a pas d’image à éteindre', () async {
        await play(_make(work, 'son.flac', picture: false), MediaType.audio);
        expect(await controller.handle(const ToggleAudioOnly()), isFalse);
        expect(sink.state.audioOnly, isFalse);
      });
    },
  );
}
