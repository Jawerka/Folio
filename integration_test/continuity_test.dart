import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:integration_test/integration_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:path/path.dart' as p;
import 'package:folio/main.dart';
import 'package:folio/core/models.dart';
import 'package:folio/core/store.dart';

class _PickedFolder extends FileSelectorPlatform {
  _PickedFolder(this.path);
  final String path;
  @override
  Future<String?> getDirectoryPath({
    String? initialDirectory,
    String? confirmButtonText,
  }) async => path;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'Translate, play, revise an earlier turn, regenerate, collect facts and move the project',
    (tester) async {
      final work = Directory.systemTemp.createTempSync('folio-playtest-');
      final lib = Library(Directory(p.join(work.path, 'home')))..open();
      final prefs = Preferences();
      prefs.connection.model = 'previously-loaded-model';
      final project = lib.create(
        'Лунный порт',
        Character({
          'name': 'Ива',
          'description': 'A watchmaker who collects silver keys.',
          'first_mes': 'Welcome to the workshop, {{user}}!',
        }),
        'Мастерская',
        'Игрок',
      );
      final scene = project.stories.single;
      project.memoryEvery = 4;
      lib.saveProject(project);
      final boundary = GlobalKey();
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f.first);
        await tester.tap(f.first);
        await tester.pump(const Duration(milliseconds: 300));
      }

      Future<void> wait(bool Function() check) async {
        final deadline = DateTime.now().add(const Duration(minutes: 2));
        while (!check() && DateTime.now().isBefore(deadline)) {
          await tester.pump(const Duration(milliseconds: 120));
          if (find.byType(SnackBar).evaluate().isNotEmpty) {
            fail(
              (tester.widget<SnackBar>(find.byType(SnackBar)).content as Text)
                      .data ??
                  'Request failed',
            );
          }
        }
        expect(check(), isTrue);
      }

      Future<void> send(String text) async {
        final before = scene.turns.length;
        await tester.enterText(find.byType(TextField), text);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(
          scene.turns.length,
          greaterThan(before),
          reason: 'Enter should submit the composed message',
        );
        await wait(() => scene.turns.length == before + 2);
        await tester.pumpAndSettle();
      }

      Future<void> menu(Turn turn, String action) async {
        final row = find.byKey(ObjectKey(turn));
        if (row.evaluate().isEmpty) {
          final history = find.byKey(ValueKey('${project.id}/${scene.id}'));
          final list = find
              .descendant(of: history, matching: find.byType(Scrollable))
              .first;
          await tester.scrollUntilVisible(row, -240, scrollable: list);
          await tester.pumpAndSettle();
        }
        await tap(
          find.descendant(
            of: row,
            matching: find.byTooltip('Действия с постом'),
          ),
        );
        await tap(find.text(action));
      }

      final originalPicker = FileSelectorPlatform.instance;
      try {
        await tester.pumpWidget(
          RepaintBoundary(
            key: boundary,
            child: Folio(lib: lib, prefs: prefs, projects: [project]),
          ),
        );
        await tester.pumpAndSettle();
        await wait(
          () =>
              prefs.connection.confirmed &&
              prefs.connection.serviceLimit != null,
        );
        expect(prefs.connection.model, isNot('previously-loaded-model'));
        expect(lib.loadPrefs().contextLimit, prefs.connection.serviceLimit);
        expect(find.text(prefs.connection.model), findsWidgets);
        await tap(find.text('Карточка персонажа'));
        await tap(find.text('Перевести на русский'));
        await wait(
          () => find.textContaining('Перевод готов.').evaluate().isNotEmpty,
        );
        await tap(find.text('Сохранить'));
        await tester.pumpAndSettle();
        expect(project.character.greeting, contains('{{user}}'));
        expect(RegExp('[А-Яа-я]').hasMatch(scene.turns.single.text), true);
        await send(
          'Я протягиваю тебе жетон. На нём написано ORBIT-741. Повтори только этот код.',
        );
        await send(
          'В нашей мастерской серебряный ключ лежит в зелёной шкатулке. Коротко кивни.',
        );
        await wait(() => scene.covered == 5);
        expect(scene.memory.expand((b) => b.facts), isNotEmpty);
        final later = scene.turns.last.text;
        await menu(scene.turns[1], 'Изменить пост');
        await tester.enterText(
          find.byType(TextFormField),
          'Я протягиваю тебе жетон. На нём написано LUNA-902. Повтори только этот код.',
        );
        await tap(find.text('Сохранить'));
        await tester.pumpAndSettle();
        expect(scene.covered, 0);
        await menu(scene.turns[2], 'Перегенерировать ответ');
        await wait(
          () => scene.turns[2].text.contains('LUNA-902') && scene.covered == 5,
        );
        expect(scene.turns.length, 5);
        expect(scene.turns.last.text, later);
        expect(scene.turns[2].text, isNot(contains('ORBIT-741')));
        await tap(find.text('Память'));
        await tester.pumpAndSettle();
        expect(find.text('Контекст запроса'), findsWidgets);
        const preview = String.fromEnvironment('FOLIO_MEMORY_PREVIEW');
        if (preview.isNotEmpty) {
          final image =
              await (boundary.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary)
                  .toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          File(preview).writeAsBytesSync(bytes!.buffer.asUint8List());
          image.dispose();
        }
        final destination = Directory(p.join(work.path, 'shelf'))..createSync();
        FileSelectorPlatform.instance = _PickedFolder(destination.path);
        await tap(find.text('Настройки'));
        await tap(find.text('Папка приключений'));
        await tap(find.text('Перенести приключения'));
        await wait(() => p.equals(lib.projectsDir.path, destination.path));
        await tester.pumpAndSettle();
        expect(
          lib.load().single.stories.single.turns[2].text,
          contains('LUNA-902'),
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      } finally {
        FileSelectorPlatform.instance = originalPicker;
        lib.close();
        work.deleteSync(recursive: true);
      }
    },
    timeout: const Timeout(Duration(minutes: 8)),
  );
}
