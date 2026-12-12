import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:folio/core/models.dart';
import 'package:folio/core/store.dart';
import 'package:folio/main.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Send a roleplay turn and illustrate it in the native Windows UI', (
    tester,
  ) async {
    final folder = Directory.systemTemp.createTempSync('folio-desktop-');
    final lib = Library(folder)..open();
    final prefs = Preferences(), project = lib.seed('Игрок');
    final boundary = GlobalKey();
    try {
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: Folio(lib: lib, prefs: prefs, projects: [project]),
        ),
      );
      await tester.pumpAndSettle();
      final story = project.stories.single;
      await tester.enterText(
        find.byType(TextField),
        'Я беру компас. Куда теперь указывает стрелка? Ответь одной короткой фразой.',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      Future<void> waitFor(bool Function() condition) async {
        final limit = DateTime.now().add(const Duration(minutes: 3));
        while (!condition() && DateTime.now().isBefore(limit)) {
          await tester.pump(const Duration(milliseconds: 150));
          if (find.byType(SnackBar).evaluate().isNotEmpty) {
            final bar = tester.widget<SnackBar>(find.byType(SnackBar));
            fail((bar.content as Text).data ?? 'Request failed');
          }
          final error = find.descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(SelectableText),
          );
          if (error.evaluate().isNotEmpty) {
            fail(
              tester.widget<SelectableText>(error.first).data ??
                  'Image prompt failed',
            );
          }
        }
        expect(condition(), isTrue);
      }

      await waitFor(() => story.turns.length >= 3);
      expect(story.turns[1].role, 'user');
      expect(story.turns.last.role, 'assistant');
      expect(story.turns.last.text.trim(), isNotEmpty);
      await tester.pumpAndSettle();
      const preview = String.fromEnvironment('FOLIO_PREVIEW');
      if (preview.isNotEmpty) {
        final node =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await node.toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        File(preview).writeAsBytesSync(bytes!.buffer.asUint8List());
        image.dispose();
      }
      await tester.tap(find.byTooltip('Иллюстрировать сцену'));
      await tester.pumpAndSettle();
      final originalReply = story.turns.last.text;
      final promptField = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      String draft() => tester.widget<TextField>(promptField).controller!.text;
      expect(draft(), originalReply);
      await tester.tap(find.text('Составить по истории'));
      await waitFor(() => draft() != originalReply && draft().isNotEmpty);
      final russian =
          '${draft()}\nЛатунный компас на старой звёздной карте, акварель';
      await tester.enterText(promptField, russian);
      await tester.tap(find.text('Нарисовать'));
      await tester.pump();
      await waitFor(() => story.turns.last.files.isNotEmpty);
      final saved = lib.load().single.stories.single;
      final illustration = saved.turns.last.files.single;
      expect(saved.turns.last.text, originalReply);
      expect(illustration.prompt, russian);
      expect(illustration.sdPrompt.toLowerCase(), contains('compass'));
      expect(illustration.sdPrompt, isNot(matches(RegExp('[А-Яа-яЁё]'))));
      expect(saved.turns.length, 3);
      expect(
        lib.media(project, saved.turns.last.files.single).lengthSync(),
        greaterThan(1000),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Иллюстрировать сцену'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Нарисовать'));
      await waitFor(() => story.turns.last.files.length == 2);
      expect(story.turns.last.files.last.sdPrompt, illustration.sdPrompt);
      expect(story.turns.length, 3);
      await tester.tap(find.text('Галерея').first);
      await tester.pumpAndSettle();
      final firstPicture = story.turns.last.files.first.file;
      await tester.tap(find.byTooltip('Перерисовать иллюстрацию').first);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(promptField).controller!.text, russian);
      await tester.enterText(promptField, 'Красный маяк на берегу моря');
      await tester.tap(find.text('Нарисовать'));
      await waitFor(() => story.turns.last.files.first.file != firstPicture);
      expect(
        story.turns.last.files.first.sdPrompt.toLowerCase(),
        contains('lighthouse'),
      );
      expect(story.turns.last.files.length, 2);
      expect(story.turns.length, 3);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Удалить иллюстрацию').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Удалить'));
      await tester.pumpAndSettle();
      expect(story.turns.last.files.length, 1);
      expect(story.turns.length, 3);
      await tester.tap(find.byTooltip('Новая история'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), 'Вторая история');
      await tester.tap(find.text('Сохранить'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Галерея').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Вложить в текущую историю'));
      await tester.pumpAndSettle();
      expect(find.byType(InputChip), findsOneWidget);
      expect(find.text('Вторая история'), findsWidgets);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    } finally {
      lib.close();
      folder.deleteSync(recursive: true);
    }
  }, timeout: const Timeout(Duration(minutes: 8)));
}
