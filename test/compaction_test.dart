import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio/core/api.dart';
import 'package:folio/core/compaction.dart';
import 'package:folio/core/models.dart';
import 'package:folio/core/store.dart';

void main() {
  late Directory folder;
  late Library lib;
  late Project project;
  late Story story;
  late Preferences prefs;
  setUp(() {
    folder = Directory.systemTemp.createTempSync('folio-compact-');
    lib = Library(folder)..open();
    project = lib.create(
      'Archive',
      Character({'name': 'Ada'}),
      'Pier',
      'Player',
    );
    story = project.stories.single;
    prefs = Preferences()..contextLimit = 4096;
  });
  tearDown(() {
    lib.close();
    folder.deleteSync(recursive: true);
  });
  test(
    'Only the middle goes to compression and the compacted request preserves its boundaries',
    () async {
      final other = lib.newStory(project, 'Hill', 'Player');
      other.turns.add(Turn('user', 'OTHER-SCENE'));
      lib.saveStory(project, other);
      for (final (i, text) in [
        'Opening',
        'Middle one',
        'Middle two',
        'Middle three',
        'Last question',
        'Last reply',
      ].indexed) {
        story.turns.add(Turn(i.isEven ? 'user' : 'assistant', text));
      }
      story.memory.add(FactBatch(0, 3, ['OLD-FACT']));
      final originals = story.turns.map((t) => t.toJson()).toList();
      final summary = await compressStory(lib, project, story, prefs, (
        messages,
        limit,
      ) async {
        final source = messages.last['content'] as String;
        for (final text in ['Middle one', 'Middle two', 'Middle three']) {
          expect(source, contains(text));
        }
        for (final text in [
          'Opening',
          'Last question',
          'Last reply',
          'OTHER-SCENE',
        ]) {
          expect(source, isNot(contains(text)));
        }
        return 'Compact middle';
      });
      story.summary = summary;
      lib.saveStory(project, story);
      final restored = lib.load().single,
          scene = restored.stories.singleWhere((s) => s.id == story.id);
      expect(scene.turns.map((t) => t.toJson()), originals);
      expect(scene.canCompress, isFalse);
      final query = await buildMessages(lib, restored, scene, prefs);
      expect(query.skip(1), [
        {'role': 'user', 'content': 'Opening'},
        {'role': 'system', 'content': 'Compact middle'},
        {'role': 'user', 'content': 'Last question'},
        {'role': 'assistant', 'content': 'Last reply'},
      ]);
      expect(query.toString(), isNot(contains('Middle one')));
      expect(query.toString(), isNot(contains('OLD-FACT')));
      expect(query.first['content'], contains('OTHER-SCENE'));
      final early = await buildMessages(lib, restored, scene, prefs, before: 2);
      expect(early.skip(1).map((m) => m['content']), ['Opening', 'Middle one']);
      expect(early.toString(), isNot(contains('Compact middle')));
      final tail = await buildMessages(lib, restored, scene, prefs, before: 4);
      expect(tail.skip(1).map((m) => m['content']), [
        'Opening',
        'Compact middle',
      ]);
      scene.summary = StorySummary(summary.end, 'Corrected by author');
      scene.turns.addAll([
        Turn('user', 'New question'),
        Turn('assistant', 'New reply'),
      ]);
      expect(scene.canCompress, isTrue);
      final later = await buildMessages(lib, restored, scene, prefs);
      expect(later.skip(1).map((m) => m['content']), [
        'Opening',
        'Corrected by author',
        'Last question',
        'Last reply',
        'New question',
        'New reply',
      ]);
      final updated = await compressStory(lib, restored, scene, prefs, (
        messages,
        _,
      ) async {
        final source = messages.last['content'] as String;
        for (final text in [
          'Corrected by author',
          'Last question',
          'Last reply',
        ]) {
          expect(source, contains(text));
        }
        for (final text in [
          'Middle one',
          'Opening',
          'New question',
          'New reply',
        ]) {
          expect(source, isNot(contains(text)));
        }
        return 'Updated';
      });
      expect(updated.end, 6);
    },
  );
  test(
    'A very long single source message is fully processed in bounded batches',
    () async {
      prefs.contextLimit = 1500;
      final text = 'Фонарь🏮' * 860;
      story.turns.addAll([
        Turn('assistant', 'First'),
        Turn('user', text),
        Turn('assistant', 'Tail A'),
        Turn('user', 'Tail B'),
      ]);
      final parts = <String>[];
      final summary = await compressStory(lib, project, story, prefs, (
        messages,
        limit,
      ) async {
        final content = messages.last['content'] as String;
        expect(
          tokenEstimate(messages.toString()) + limit,
          lessThan(prefs.contextLimit),
        );
        parts.add(content.replaceFirst('Earlier summary:\nСводка\n\n', ''));
        return 'Сводка';
      });
      expect(summary.end, 2);
      expect(parts.length, greaterThan(1));
      expect(parts.join(), endsWith(text));
      expect(story.summary, isNull);
    },
  );
  test(
    'Only four or more turns are eligible, and errors preserve the saved version',
    () async {
      for (var i = 0; i < 4; i++) {
        expect(story.canCompress, isFalse);
        story.turns.add(Turn('user', 'Scene $i'));
      }
      expect(story.canCompress, isTrue);
      story.summary = const StorySummary(2, 'Saved');
      story.turns.add(Turn('assistant', 'Continuation'));
      await expectLater(
        compressStory(lib, project, story, prefs, (_, _) async => '  '),
        throwsFormatException,
      );
      expect(story.summary!.text, 'Saved');
      prefs.contextLimit = 12;
      await expectLater(
        buildMessages(lib, project, story, prefs),
        throwsStateError,
      );
    },
  );
}
