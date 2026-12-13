import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio/core/api.dart';
import 'package:folio/core/models.dart';
import 'package:folio/core/store.dart';
import 'package:path/path.dart' as p;

void main() {
  test(
    'Legacy chats keep their player, new chats use the default and manual switches preserve authors',
    () async {
      final root = Directory.systemTemp.createTempSync('folio-personas-');
      final lib = Library(root)..open();
      addTearDown(() {
        lib.close();
        root.deleteSync(recursive: true);
      });
      final prefs = Preferences()..player = 'Мира';
      lib.savePrefs(prefs);
      final npc = Character({
        'name': 'Лира',
        'first_mes': 'Привет, {{user}}.',
        'scenario': '{{char}} ищет {{user}}.',
      });
      final project = lib.create('Башня', npc, 'Порог', 'Мира');
      final initial = project.stories.single;
      final file = File(
        p.join(lib.dir(project).path, 'stories', '${initial.id}.json'),
      );
      initial.turns.add(Turn('user', 'Я открываю дверь.'));
      file.writeAsStringSync(jsonEncode(initial.toJson()..remove('persona')));
      final original = lib.personas.original;
      const scout = PlayerPersona(
        'scout',
        'Тая',
        '{{user}} помнит код ASTRA-947.',
      );
      lib.savePersonas(PersonaBook([original, scout], original.id, scout.id));
      final restored = lib.withStarter(lib.load(), prefs.player).single;
      final story = restored.stories.single;
      expect(lib.playerFor(story).id, original.id);
      expect(story.turns.last.author, 'Мира');
      expect(lib.load().single.stories.single.persona!.id, original.id);
      final fresh = lib.newStory(restored, 'Крыша', prefs.player);
      expect(fresh.persona!.id, scout.id);
      expect(fresh.turns.single.text, 'Привет, Тая.');
      final other = lib.create('Гавань', npc, 'Ветер', 'Мира');
      expect(other.stories.single.persona!.id, scout.id);
      expect(
        contextText(lib, restored, story, prefs),
        isNot(contains('ASTRA-947')),
      );
      final prompt = contextText(lib, other, other.stories.single, prefs);
      expect(prompt, contains('Тая помнит код ASTRA-947.'));
      expect(prompt, contains('Лира ищет Тая.'));
      lib.bindPlayer(restored, fresh, original);
      expect(fresh.turns.single.text, 'Привет, Мира.');
      lib.bindPlayer(restored, story, scout);
      expect(story.turns.first.text, 'Привет, Мира.');
      final messages = await buildMessages(lib, restored, story, prefs);
      expect(messages.last['content'], '[Мира]\nЯ открываю дверь.');
      const updated = PlayerPersona('scout', 'Тая', 'Квента после правки.');
      lib.savePersonas(
        PersonaBook([original, updated], original.id, original.id),
      );
      expect(contextText(lib, restored, story, prefs), contains(updated.bio));
      expect(
        contextText(lib, restored, fresh, prefs),
        isNot(contains(updated.bio)),
      );
      final snapshot = Story.from('imported', story.toJson());
      final foreign = Directory.systemTemp.createTempSync('folio-other-home-');
      final alternate = Library(foreign)..open();
      try {
        expect(alternate.playerFor(snapshot).bio, scout.bio);
      } finally {
        alternate.close();
        foreign.deleteSync(recursive: true);
      }
      lib.close();
      final reopened = Library(root)..open();
      try {
        final saved = reopened.load().firstWhere((pr) => pr.id == project.id);
        expect(
          reopened
              .playerFor(saved.stories.firstWhere((s) => s.id == story.id))
              .bio,
          updated.bio,
        );
        expect(
          reopened
              .playerFor(saved.stories.firstWhere((s) => s.id == fresh.id))
              .id,
          original.id,
        );
      } finally {
        reopened.close();
      }
    },
  );
}
