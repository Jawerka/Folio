import 'dart:io';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio/core/models.dart';
import 'package:folio/core/api.dart';
import 'package:folio/core/assistant_tasks.dart';
import 'package:folio/core/store.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory work;
  late Library lib;
  late Project project;
  late Story story;
  setUp(() {
    work = Directory.systemTemp.createTempSync('folio-upgrade-');
    lib = Library(Directory(p.join(work.path, 'home')))..open();
    project = lib.create(
      'A',
      Character({'name': 'Keeper'}),
      'First',
      'Player',
      world: 'PINNED',
    );
    story = project.stories.first;
  });
  tearDown(() {
    lib.close();
    work.deleteSync(recursive: true);
  });

  test(
    'Restart finishes an interrupted adventure deletion and ignores unrelated folders',
    () {
      final other = lib.create(
        'B',
        Character({'name': 'Sky'}),
        'Harbor',
        'Player',
      );
      final neighbor = Directory(
        p.join(lib.projectsDir.path, '.folio-removal-personal', 'contents'),
      )..createSync(recursive: true);
      final personal = File(p.join(neighbor.path, 'notes.txt'))
        ..writeAsStringSync('Keep');
      final stage = lib.stageProjectDeletion(project);
      expect(
        File(p.join(stage.path, 'contents', 'world.md')).existsSync(),
        isTrue,
      );
      lib.close();
      lib.open();
      expect(lib.load().single.id, other.id);
      expect(stage.existsSync(), isFalse);
      expect(personal.readAsStringSync(), 'Keep');
    },
  );

  test(
    'Deleting a chat checks its owner and rolls back a replacement on a file error',
    () {
      final other = lib.create(
        'B',
        Character({'name': 'Sky'}),
        'Other',
        'Player',
      );
      expect(
        () => lib.deleteStory(other, story, 'Fresh', 'Player'),
        throwsStateError,
      );
      final path = p.join(lib.dir(project).path, 'stories', '${story.id}.json');
      final file = File(path);
      final backup = file.renameSync('$path.bak');
      final obstacle = Directory(path)..createSync();
      expect(
        () => lib.deleteStory(project, story, 'Fresh', 'Player'),
        throwsA(isA<FileSystemException>()),
      );
      expect(project.stories, [story]);
      obstacle.deleteSync();
      backup.renameSync(path);
      final reopened = lib.load();
      expect(
        reopened.firstWhere((p) => p.id == project.id).stories.single.id,
        story.id,
      );
      expect(
        reopened.firstWhere((p) => p.id == other.id).stories.single.id,
        other.stories.single.id,
      );
    },
  );

  test(
    'Full context while it fits, then recent turns and relevant earlier evidence',
    () async {
      final other = lib.newStory(project, 'Elsewhere', 'Player');
      other.turns.add(Turn('user', 'Azurite password MOON-414'));
      story.turns.addAll(
        List.generate(
          80,
          (i) => Turn('user', 'Scene $i ${'A tiny animal. ' * 13}'),
        ),
      );
      story.turns.add(Turn('user', 'Which Azurite password?'));
      story.memory.add(FactBatch(0, 8, ['PERSISTED']));
      lib.saveStory(project, story);
      final plan = planContext(
        lib,
        project,
        story,
        Preferences()..contextLimit = 2048,
      );
      expect(plan.system, contains('MOON-414'));
      expect(plan.system, contains('PERSISTED'));
      expect(plan.recent.last, story.turns.last);
      expect(plan.omitted, greaterThan(0));
      expect(plan.fits, true);
      final all = planContext(
        lib,
        project,
        story,
        Preferences()..contextLimit = 128000,
      );
      expect(all.recent.length, story.turns.length);
      expect(all.omitted, 0);
      expect(
        lib.load().single.stories.firstWhere((s) => s.id == story.id).covered,
        8,
      );
    },
  );
  test(
    'Regeneration reads the edited prefix and excludes later facts, turns and triggers',
    () async {
      story.turns.addAll([
        Turn('user', 'new name'),
        Turn('assistant', 'old reply'),
        Turn('user', 'FUTURE'),
      ]);
      story.memory.add(FactBatch(0, 3, ['LATE FACT']));
      project.lore.add(Lore(['FUTURE'], 'LATE TRIGGER'));
      final messages = await buildMessages(
        lib,
        project,
        story,
        Preferences(),
        before: 1,
      );
      expect(messages.last['content'], 'new name');
      for (final x in ['old reply', 'FUTURE', 'LATE FACT', 'LATE TRIGGER']) {
        expect(jsonEncode(messages), isNot(contains(x)));
      }
    },
  );
  test(
    'Move verifies bytes, preserves destination projects, resumes on reopen and can switch without moving',
    () async {
      final dest = Directory(p.join(work.path, 'dest'))..createSync();
      final src = lib.dir(project);
      final note = Directory(p.join(src.path, 'nested'))..createSync();
      File(p.join(note.path, 'world.txt')).writeAsStringSync('nested note');
      final media = Attachment('test.png', 'image');
      lib
          .media(project, media)
          .writeAsBytesSync(List.generate(6000, (i) => i % 256));
      story.turns.add(Turn('user', 'Image', files: [media]));
      lib.saveStory(project, story);
      final result = await lib.relocate(dest, move: true);
      expect(result.$2, isEmpty);
      expect(src.existsSync(), false);
      expect(result.$1.single.id, project.id);
      lib.close();
      lib = Library(lib.root)..open();
      expect(p.equals(lib.projectsDir.path, dest.path), true);
      expect(lib.media(project, media).lengthSync(), 6000);
      expect(
        lib
            .documents(project)
            .any((f) => f.readAsStringSync() == 'nested note'),
        true,
      );
      final empty = Directory(p.join(work.path, 'another'))..createSync();
      expect((await lib.relocate(empty, move: false)).$1, isEmpty);
      expect(Directory(p.join(dest.path, project.id)).existsSync(), true);
      expect((await lib.relocate(dest, move: false)).$1.single.id, project.id);
    },
  );
  test(
    'An incompatible destination or nested path leaves the original library usable',
    () async {
      final dest = Directory(p.join(work.path, 'conflict'))..createSync();
      final conflicting = Directory(p.join(dest.path, project.id))
        ..createSync();
      File(
        p.join(conflicting.path, 'keep.txt'),
      ).writeAsStringSync('do not change');
      await expectLater(
        lib.relocate(dest, move: true),
        throwsA(isA<FileSystemException>()),
      );
      await expectLater(
        lib.relocate(lib.dir(project), move: true),
        throwsFormatException,
      );
      expect(lib.load().single.title, 'A');
      expect(
        File(p.join(conflicting.path, 'keep.txt')).readAsStringSync(),
        'do not change',
      );
    },
  );
  test(
    'Card translation preserves metadata, macros, original activation keys and nested data',
    () async {
      final card = {
        'name': 'Twilight',
        'first_mes': 'Hello {{user}}',
        'alternate_greetings': ['Hi'],
        'extensions': {'id': 15},
        'character_book': {
          'entries': [
            {
              'keys': ['moon'],
              'content': 'Moonrise',
            },
          ],
        },
      };
      final result = await translateCard(card, (m) async {
        final words = jsonDecode(m.last['content']) as List;
        return jsonEncode(
          words
              .map(
                (s) => {
                  'Hello {{user}}': 'Привет {{user}}',
                  'Hi': 'Здравствуй',
                  'moon': 'луна',
                  'Moonrise': 'Восход луны',
                }[s],
              )
              .toList(),
        );
      });
      expect(result['first_mes'], 'Привет {{user}}');
      expect(card['first_mes'], 'Hello {{user}}');
      expect(result['character_book']['entries'][0]['keys'], ['moon', 'луна']);
      expect(result['extensions'], {'id': 15});
      await expectLater(
        translateCard(card, (m) async => '[]'),
        throwsFormatException,
      );
    },
  );
}
