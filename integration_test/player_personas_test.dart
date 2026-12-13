import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:folio/core/models.dart';
import 'package:folio/core/store.dart';
import 'package:folio/main.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  FlutterSecureStorage.setMockInitialValues({});
  testWidgets(
    'Choose a player, send their backstory to the local LLM and keep independent chat bindings',
    (tester) async {
      final folder = Directory.systemTemp.createTempSync('folio-persona-play-');
      final lib = Library(folder)..open();
      addTearDown(() {
        lib.close();
        folder.deleteSync(recursive: true);
      });
      tester.testTextInput.register();
      addTearDown(tester.testTextInput.unregister);
      final prefs = Preferences()
        ..writingTools = true
        ..autoSuggest = true;
      final project = lib.seed('Игрок')..memoryEvery = 0;
      final story = project.stories.single;
      final boundary = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: Folio(lib: lib, prefs: prefs, projects: [project]),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f.first);
        await tester.pumpAndSettle();
        await tester.tap(f.first);
        await tester.pumpAndSettle();
      }

      await tap(find.byTooltip('Герой игрока'));
      await tap(find.widgetWithText(FilledButton, 'Новый герой'));
      await tester.enterText(find.byType(TextFormField).at(0), 'Тая');
      expect(find.byTooltip('Развернуть поле «Имя героя»'), findsNothing);
      await tap(find.byTooltip('Развернуть поле «Квента»'));
      await tap(find.byTooltip('Редактировать весь исходник'));
      await tester.enterText(
        find.byType(TextField).last,
        'Тая — курьер в обсерватории. Её позывной ASTRA-947.',
      );
      await tap(find.byTooltip('Свернуть поле'));
      await tap(find.widgetWithText(FilledButton, 'Сохранить'));
      await tap(find.byTooltip('Для новых чатов: Тая'));
      expect(lib.personas.defaultProfile.name, 'Тая');
      expect(lib.playerFor(story).name, 'Игрок');
      const preview = String.fromEnvironment('FOLIO_PERSONAS_PREVIEW');
      if (preview.isNotEmpty) {
        final rendered =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await rendered.toImage();
        try {
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          File(preview).writeAsBytesSync(bytes!.buffer.asUint8List());
        } finally {
          image.dispose();
        }
      }
      await tap(find.widgetWithText(ListTile, 'Тая'));
      expect(lib.playerFor(story).name, 'Тая');
      await tester.enterText(
        find.byType(TextField),
        'Какой позывной у моего персонажа? Ответь только его позывным из квенты.',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      final limit = DateTime.now().add(const Duration(minutes: 2));
      while (story.turns.length < 3 && DateTime.now().isBefore(limit)) {
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.byType(SnackBar), findsNothing);
      }
      expect(story.turns.last.text.toUpperCase(), contains('ASTRA-947'));
      expect(story.turns[1].author, 'Тая');
      Future<void> waitFor(Finder f) async {
        final until = DateTime.now().add(const Duration(minutes: 2));
        while (f.evaluate().isEmpty && DateTime.now().isBefore(until)) {
          await tester.pump(const Duration(milliseconds: 100));
          expect(find.byType(SnackBar), findsNothing);
        }
        expect(f, findsWidgets);
      }

      await waitFor(find.text('Tab · принять'));
      final input = tester.widget<TextField>(find.byType(TextField));
      final suggestion = input.decoration!.hintText!;
      expect(suggestion.trim(), isNotEmpty);
      expect(input.controller!.text, isEmpty);
      await tap(find.byTooltip('Предложить другой ход'));
      await waitFor(find.text('2 / 2'));
      final alternative = tester
          .widget<TextField>(find.byType(TextField))
          .decoration!
          .hintText!;
      expect(alternative, isNot(suggestion));
      expect(input.controller!.text, isEmpty);
      await tap(find.byTooltip('Предыдущий вариант'));
      expect(
        tester.widget<TextField>(find.byType(TextField)).decoration!.hintText,
        suggestion,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(input.controller!.text, suggestion);
      expect(story.turns, hasLength(3));
      await tester.enterText(find.byType(TextField), '');
      await tap(find.byTooltip('Помощник письма (Ctrl+Q)'));
      await tester.enterText(
        find.widgetWithText(TextField, 'Задание'),
        'Вставь только точный позывной моего героя из квенты.',
      );
      await tap(find.byTooltip('Отправить задание'));
      await waitFor(find.text('Tab · принять'));
      expect(input.controller!.text.toUpperCase(), contains('ASTRA-947'));
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(story.turns, hasLength(3));
      await tap(find.byTooltip('Новая история'));
      await tester.enterText(find.byType(TextFormField), 'Другая сцена');
      await tap(find.byType(DropdownButtonFormField<PlayerPersona>));
      await tap(find.text('Игрок').last);
      await tap(find.widgetWithText(FilledButton, 'Сохранить'));
      expect(lib.playerFor(project.stories.last).name, 'Игрок');
      await tap(find.byTooltip(story.title));
      expect(find.widgetWithText(TextButton, 'Тая'), findsOneWidget);
      final saved = lib.load().single;
      expect(
        lib.playerFor(saved.stories.firstWhere((s) => s.id == story.id)).name,
        'Тая',
      );
      expect(tester.takeException(), isNull);
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
