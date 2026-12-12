import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:folio/core/models.dart';
import 'package:folio/core/store.dart';
import 'package:folio/main.dart';
import 'package:path/path.dart' as p;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'Cancel or delete an entire adventure, then reopen an empty library',
    (tester) async {
      final folder = Directory.systemTemp.createTempSync(
        'folio-adventure-delete-',
      );
      final lib = Library(folder)..open(), prefs = Preferences();
      addTearDown(() {
        lib.close();
        folder.deleteSync(recursive: true);
      });
      prefs.connection
        ..autoModel = false
        ..autoContext = false;
      final first = lib.seed('Игрок'),
          second = lib.create(
            'Маяк',
            Character({'name': 'Ива'}),
            'Встреча',
            'Игрок',
          );
      lib.newStory(second, 'Возвращение', 'Игрок');
      final third = lib.create(
        'Порт',
        Character({'name': 'Лея'}),
        'Прибытие',
        'Игрок',
      );
      final world = File(p.join(lib.dir(second).path, 'notes.txt'))
        ..writeAsStringSync('Заметка');
      final saved = lib.media(second, Attachment('scene.mp4', 'Сцена'))
        ..writeAsBytesSync([1, 2, 3]);
      final external = File(p.join(folder.path, 'original-card.png'))
        ..writeAsBytesSync([5, 4, 3]);
      lib.savePrefs(prefs);
      await tester.pumpWidget(
        Folio(lib: lib, prefs: prefs, projects: [first, second, third]),
      );
      await tester.pumpAndSettle();
      Future<void> tap(Finder what) async {
        await tester.ensureVisible(what);
        await tester.pumpAndSettle();
        await tester.tap(what);
        await tester.pumpAndSettle();
      }

      Future<void> waitForPurge() async {
        final until = DateTime.now().add(const Duration(seconds: 10));
        bool pending() => lib.projectsDir.listSync().any(
          (f) => p.basename(f.path).startsWith('.folio-removal-'),
        );
        while (pending() && DateTime.now().isBefore(until)) {
          await tester.pump(const Duration(milliseconds: 40));
        }
        expect(pending(), isFalse);
        await tester.pumpAndSettle();
      }

      Future<void> picker() => tap(find.text(first.title).first);
      const warning =
          'Все чаты и вся информация этого приключения будут удалены безвозвратно.';
      final confirm = find.text('Удалить приключение');
      await tester.enterText(find.byType(TextField), 'Мой черновик');
      await picker();
      expect(find.text('Мои приключения'), findsOneWidget);
      await tap(find.byTooltip('Удалить приключение «Маяк»'));
      expect(find.text(warning), findsOneWidget);
      expect(find.text('Персонаж — Ива. Чатов — 2.'), findsOneWidget);
      expect(find.text(lib.dir(second).path), findsOneWidget);
      await tap(find.text('Отмена'));
      expect(world.existsSync(), isTrue);
      expect(saved.existsSync(), isTrue);
      await tap(find.byTooltip('Удалить приключение «Маяк»'));
      await tap(confirm);
      await waitForPurge();
      expect(
        lib.load().map((p) => p.id),
        unorderedEquals([first.id, third.id]),
      );
      expect(lib.dir(second).existsSync(), isFalse);
      expect(external.readAsBytesSync(), [5, 4, 3]);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'Мой черновик',
      );
      await tap(find.text('Карточка персонажа'));
      await tap(find.byTooltip('Удалить персонажа и приключение'));
      expect(find.text(warning), findsOneWidget);
      await tap(confirm);
      await waitForPurge();
      expect(lib.loadPrefs().projectId, third.id);
      expect(lib.load().single.id, third.id);
      await tap(find.text('Порт').first);
      await tap(find.byTooltip('Удалить приключение «Порт»'));
      await tap(confirm);
      await waitForPurge();
      expect(find.text('Приключений пока нет'), findsOneWidget);
      expect(lib.dir(first).existsSync(), isFalse);
      expect(lib.loadPrefs().projectId, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      lib.close();
      lib.open();
      final reopened = lib.withStarter(lib.load(), prefs.player);
      expect(reopened, isEmpty);
      await tester.pumpWidget(
        Folio(lib: lib, prefs: lib.loadPrefs(), projects: reopened),
      );
      await tester.pumpAndSettle();
      expect(find.text('Импорт карточки'), findsOneWidget);
      await tap(find.text('Создать приключение'));
      await tester.enterText(find.byType(TextFormField).at(0), 'Остров');
      await tester.enterText(find.byType(TextFormField).at(1), 'Рея');
      await tap(find.text('Создать'));
      expect(lib.load().single.title, 'Остров');
      expect(find.text('Остров'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );
}
