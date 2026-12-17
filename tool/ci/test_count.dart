// Compte les tests réellement passés dans un rapport JSON de `flutter test`
// (--file-reporter json:…), et le dit en annotation.
//
// Un test sauté compte comme réussi pour la CI : une étape pouvait passer au
// vert sans avoir rien vérifié. Ce script échoue s'il en manque.
//
// Usage : dart run tool/ci/test_count.dart rapport.json "Titre" minimum
import 'dart:convert';
import 'dart:io';

void main(List<String> args) {
  if (args.length != 3) {
    stderr.writeln('Usage : dart run tool/ci/test_count.dart rapport.json "Titre" minimum');
    exit(64);
  }
  final report = File(args[0]);
  final title = args[1];
  final minimum = int.parse(args[2]);
  if (!report.existsSync()) {
    stdout.writeln('::error title=$title::Rapport introuvable : ${args[0]}');
    exit(1);
  }

  var passed = 0;
  var skipped = 0;
  for (final line in report.readAsLinesSync()) {
    if (line.trim().isEmpty) continue;
    final Object? decoded;
    try {
      decoded = jsonDecode(line);
    } on FormatException {
      continue;
    }
    if (decoded is! Map<String, Object?>) continue;
    // Les tests cachés sont les « setUpAll » et « tearDownAll » du runner.
    if (decoded['type'] != 'testDone' || decoded['hidden'] == true) continue;
    if (decoded['skipped'] == true) {
      skipped++;
    } else if (decoded['result'] == 'success') {
      passed++;
    }
  }

  final ok = passed >= minimum && skipped == 0;
  final level = ok ? 'notice' : 'error';
  stdout.writeln('::$level title=$title::$passed vérifications faites, $skipped sautées '
      '(au moins $minimum attendues).');
  exit(ok ? 0 : 1);
}
