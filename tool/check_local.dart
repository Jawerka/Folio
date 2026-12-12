import 'dart:io';
import 'package:folio/core/api.dart';
import 'package:folio/core/cards.dart';
import 'package:folio/core/models.dart';
import 'package:folio/core/store.dart';
import 'package:path/path.dart' as p;

/// Opt-in smoke test against the configured LAN servers. Uses a temporary library.
Future<void> main(List<String> args) async {
  final dir = await Directory.systemTemp.createTemp('folio-check-');
  final lib = Library(dir)..open(), api = Api(), s = Preferences();
  try {
    if (args.length == 2) {
      final card = readCard(args[0]);
      final names = cardNames(args[1]);
      final archived = readCard(
        args[1],
        names.firstWhere((n) => n.endsWith('Moondancer.png')),
      );
      stdout.writeln(
        'Cards: ${card.character.name}, ${names.length} archive entries, ${archived.character.name}',
      );
    }
    (await api.catalog(s, '')).apply(s.connection);
    final project = lib.create(
      'Test',
      Character({'name': 'Archivist'}),
      'Earlier',
      'Player',
    );
    project.stories.first.turns.add(
      Turn('user', 'The copper archive code is ORBIT-741.'),
    );
    lib.saveStory(project, project.stories.first);
    final current = lib.newStory(project, 'Now', 'Player');
    lib.create(
      'Separate',
      Character({'name': 'FOREIGN-CANARY-990'}),
      'Other',
      'Player',
    );
    current.turns.add(
      Turn(
        'user',
        'Return only the copper archive code from our earlier story.',
      ),
    );
    Future<String> reply() async {
      final payload = await buildMessages(lib, project, current, s);
      if (payload.toString().contains('FOREIGN-CANARY')) {
        throw StateError('Project isolation failed');
      }
      return api.complete(s.connection, '', payload).join();
    }

    final answer = await reply();
    if (!answer.contains('ORBIT-741')) {
      throw StateError('Recall failed: $answer');
    }
    stdout.writeln('Cross-story recall and isolation: $answer');
    for (final video in [false, true]) {
      final file = File(p.join(dir.path, video ? 'sample.mp4' : 'sample.png'));
      final proc = await Process.run('ffmpeg', [
        '-v',
        'error',
        '-f',
        'lavfi',
        '-i',
        'color=c=${video ? 'blue' : 'red'}:s=128x128:d=1',
        if (!video) ...['-frames:v', '1'],
        file.path,
      ]);
      if (proc.exitCode != 0) throw StateError(proc.stderr.toString());
      final attachment = await lib.importMedia(project, file);
      for (final native in video ? [false, true] : [false]) {
        s.nativeVideo = native;
        current.turns = [
          Turn(
            'user',
            'What is the solid color in this attachment? Answer in English with just the color.',
            files: [attachment],
          ),
        ];
        final result = await reply();
        if (!result.toLowerCase().contains(video ? 'blue' : 'red')) {
          throw StateError('Vision failed: $result');
        }
        stdout.writeln(
          '${video ? (native ? 'Native video' : 'Video frames') : 'Image'}: $result',
        );
      }
    }
    final bytes = await api.illustrate(
      s.sdUrl,
      'a small brass compass, centered, clean ink illustration',
      width: 512,
      height: 512,
      steps: 8,
    );
    if (bytes.length < 100 || bytes[0] != 137) {
      throw StateError('Invalid generated PNG');
    }
    stdout.writeln('Forge: ${bytes.length} PNG bytes');
  } finally {
    api.close();
    lib.close();
    await dir.delete(recursive: true);
  }
}
