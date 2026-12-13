import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio/core/api.dart';
import 'package:folio/core/assistant_tasks.dart';
import 'package:folio/core/models.dart';
import 'package:folio/core/store.dart';

void main() {
  test(
    'Writing uses the full active story or the edited summary, and never silently drops the beginning',
    () async {
      final folder = Directory.systemTemp.createTempSync(
        'folio-writing-context-',
      );
      final lib = Library(folder)..open();
      addTearDown(() {
        lib.close();
        folder.deleteSync(recursive: true);
      });
      final project = lib.create(
        'Маяк',
        Character({'name': 'Ива', 'first_mes': 'НАЧАЛО'}),
        'Порт',
        'Тая',
      );
      project.lore.add(Lore(['калитка'], 'LORE-947'));
      final story = project.stories.single;
      story.turns.addAll([
        Turn('user', 'СЕКРЕТ-${'Память героя. ' * 600}'),
        Turn('assistant', 'Письмо из порта'),
        Turn('user', 'Открываю письмо'),
      ]);
      final prefs = Preferences()..contextLimit = 32000;
      const task = 'Напиши короткий ответ';
      Future<List<Json>> messages() => buildMessages(
        lib,
        project,
        story,
        prefs,
        draft: 'калитка',
        playerTask: task,
      );
      final full = await messages();
      expect(full.first['content'], contains('LORE-947'));
      expect(full.first['content'], contains('human player'));
      expect(full.last['content'], task);
      expect(
        full.sublist(1, full.length - 1).map((v) => v['content']),
        story.turns.map((v) => v.text),
      );
      prefs.contextLimit = 1100;
      await expectLater(messages(), throwsStateError);
      story.summary = const StorySummary(2, 'Исправленная сводка');
      final compressed = await messages();
      expect(jsonEncode(compressed), isNot(contains('СЕКРЕТ')));
      expect(compressed.sublist(1).map((m) => m['content']), [
        'НАЧАЛО',
        'Исправленная сводка',
        'Письмо из порта',
        'Открываю письмо',
        task,
      ]);
      final oversized = buildMessages(
        lib,
        project,
        story,
        prefs,
        playerTask: task * 1000,
      );
      await expectLater(oversized, throwsStateError);
    },
  );
  test(
    'Writing options preserve replacement whitespace and the switches are independent',
    () {
      expect(playerWritingOptions('{"items":[" word ","\u0020word ",""]}'), [
        ' word ',
      ]);
      final legacy = Preferences.from({});
      expect(legacy.writingTools, isFalse);
      expect(legacy.autoSuggest, isFalse);
      for (final writing in [true, false]) {
        legacy.writingTools = writing;
        legacy.autoSuggest = !writing;
        final saved = Preferences.from(legacy.toJson());
        expect(saved.writingTools, writing);
        expect(saved.autoSuggest, !writing);
      }
    },
  );
}
