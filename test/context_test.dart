import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio/core/api.dart';
import 'package:folio/core/models.dart';
import 'package:folio/core/store.dart';
import 'package:path/path.dart' as p;

void main() {
  test(
    'Context follows project ownership after restart and reads externally edited notes',
    () async {
      final folder = Directory.systemTemp.createTempSync('folio-context-');
      final lib = Library(folder)..open();
      addTearDown(() {
        lib.close();
        folder.deleteSync(recursive: true);
      });
      final a = lib.create('A', Character({'name': 'A'}), 'Earlier', 'U'),
          b = lib.create(
            'B',
            Character({'name': 'FOREIGN-CARD'}),
            'Elsewhere',
            'U',
            world: 'FOREIGN-WORLD',
          );
      a.stories.first.turns.add(Turn('user', 'other story detail'));
      lib.saveStory(a, a.stories.first);
      a.lore.addAll([
        Lore(['замок'], 'OPEN-LORE'),
        Lore(['парус'], 'UNMATCHED'),
        Lore(['замок'], 'DISABLED', enabled: false),
      ]);
      lib.saveProject(a);
      final sub = Directory(p.join(lib.dir(a).path, 'notes'))..createSync();
      File(
        p.join(sub.path, 'player.txt'),
      ).writeAsStringSync('updated player notes');
      final current = lib.newStory(a, 'Here', 'U');
      current.turns.add(Turn('user', 'ЗАМОК'));
      lib.saveStory(a, current);
      final restored = lib.load().firstWhere((pr) => pr.id == a.id);
      final after = restored.stories.singleWhere((s) => s.id == current.id);
      final messages = await buildMessages(lib, restored, after, Preferences());
      final system = messages.first['content'] as String;
      for (final expected in [
        'other story detail',
        'updated player notes',
        'OPEN-LORE',
      ]) {
        expect(system, contains(expected));
      }
      for (final excluded in ['FOREIGN', 'UNMATCHED', 'DISABLED']) {
        expect(system, isNot(contains(excluded)));
      }
      expect(() => contextText(lib, b, after, Preferences()), throwsStateError);
      expect(
        () => lib.media(a, Attachment('../world.md', 'x')),
        throwsFormatException,
      );
    },
  );
}
