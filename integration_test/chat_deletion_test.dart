import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:folio/core/api.dart';
import 'package:folio/core/models.dart';
import 'package:folio/core/store.dart';
import 'package:folio/main.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'Confirm a specific chat, preserve other drafts and reopen the project',
    (tester) async {
      final folder = Directory.systemTemp.createTempSync('folio-chat-delete-');
      final lib = Library(folder)..open();
      addTearDown(() {
        lib.close();
        folder.deleteSync(recursive: true);
      });
      final prefs = Preferences();
      prefs.connection
        ..autoModel = false
        ..autoContext = false;
      final project = lib.create(
        'Архив',
        Character({'name': 'Мира'}),
        'Маяк',
        'Игрок',
      );
      final lighthouse = project.stories.single;
      final bridge = lib.newStory(project, 'Мост', 'Игрок');
      final forest = lib.newStory(project, 'Лес', 'Игрок');
      final movie = Attachment('scene.mp4', 'Сцена');
      lib.media(project, movie).writeAsBytesSync([1, 2]);
      forest.turns.add(Turn('user', 'Затерянная тропа', files: [movie]));
      forest.memory.add(FactBatch(0, 1, ['Секрет дуба']));
      lib.saveStory(project, forest);
      final otherProject = lib.create(
        'Остров',
        Character({'name': 'Кай'}),
        'Лес',
        'Игрок',
      );
      await tester.pumpWidget(
        Folio(lib: lib, prefs: prefs, projects: [project, otherProject]),
      );
      await tester.pumpAndSettle();

      Finder trash(String title) => find.byTooltip('Удалить чат «$title»');
      Finder confirm(String title) =>
          find.byTooltip('Подтвердить удаление «$title»');
      String draft() =>
          tester.widget<TextField>(find.byType(TextField)).controller!.text;
      Future<void> tap(Finder what) async {
        await tester.tap(what);
        await tester.pumpAndSettle();
      }

      await tester.enterText(find.byType(TextField), 'Черновик маяка');
      expect(draft(), 'Черновик маяка', reason: 'enter the first draft');
      await tap(find.text(bridge.title).first);
      expect(prefs.storyId, bridge.id);
      await tap(find.byType(TextField));
      await tester.enterText(find.byType(TextField), 'Черновик моста');
      expect(draft(), 'Черновик моста', reason: 'enter the second draft');
      await tap(trash(lighthouse.title));
      expect(
        draft(),
        'Черновик моста',
        reason: 'first tap preserves the active draft',
      );
      final armedButton = tester.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.delete_forever),
      );
      expect(
        armedButton.style!.backgroundColor!.resolve({}),
        Theme.of(tester.element(confirm(lighthouse.title))).colorScheme.error,
      );
      expect(
        lib.load().firstWhere((p) => p.id == project.id).stories.length,
        3,
      );
      await tap(trash(forest.title));
      expect(confirm(lighthouse.title), findsNothing);
      expect(draft(), 'Черновик моста');
      expect(contextText(lib, project, bridge, prefs), contains('Секрет дуба'));
      await tap(confirm(forest.title));
      expect(project.stories, [lighthouse, bridge]);
      expect(draft(), 'Черновик моста');
      final context = contextText(lib, project, bridge, prefs);
      expect(context, isNot(contains('Секрет дуба')));
      expect(context, isNot(contains('Затерянная тропа')));
      expect(lib.media(project, movie).existsSync(), isTrue);

      await tap(trash(bridge.title));
      await tap(find.byType(TextField));
      expect(confirm(bridge.title), findsNothing);
      await tap(trash(bridge.title));
      await tap(confirm(bridge.title));
      expect(prefs.storyId, lighthouse.id);
      expect(draft(), 'Черновик маяка');
      await tap(trash(lighthouse.title));
      await tap(confirm(lighthouse.title));
      final newStory = project.stories.single;
      expect(newStory.title, 'Новая история');
      expect(newStory.id, isNot(lighthouse.id));
      expect(draft(), isEmpty);
      final reopened = lib.load();
      expect(
        reopened.firstWhere((p) => p.id == project.id).stories.single.id,
        newStory.id,
      );
      expect(lib.loadPrefs().storyId, newStory.id);
      expect(
        reopened.firstWhere((p) => p.id == otherProject.id).stories.single.id,
        otherProject.stories.single.id,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
