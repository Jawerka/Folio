import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:folio/core/models.dart';
import 'package:folio/core/store.dart';
import 'package:folio/main.dart';
import 'package:folio/ui/history_scrollbar.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  FlutterSecureStorage.setMockInitialValues({});
  testWidgets(
    'Manually compress a scene, edit the system post and continue using the LAN model',
    (tester) async {
      final folder = Directory.systemTemp.createTempSync('folio-compact-ui-');
      final lib = Library(folder)..open(), prefs = Preferences();
      addTearDown(() {
        lib.close();
        folder.deleteSync(recursive: true);
      });
      final project = lib.create(
        'Маяк',
        Character({'name': 'Смотритель'}),
        'Встреча',
        prefs.player,
      )..memoryEvery = 0;
      final story = project.stories.single;
      story.turns.addAll([
        Turn('assistant', 'На остров опускается туман.'),
        Turn(
          'user',
          'Я принёс старую карту побережья. На ней нарисован заброшенный маяк. Я разворачиваю карту на столе.',
        ),
        Turn(
          'assistant',
          'Смотритель находит на карте старую тропу и обводит её карандашом. К маяку можно пройти вдоль берега до прилива.',
        ),
        Turn('user', 'Я складываю карту. Мы успеем?'),
        Turn('assistant', 'Да, если выйдем сейчас.'),
      ]);
      lib.saveStory(project, story);
      await tester.pumpWidget(
        Folio(lib: lib, prefs: prefs, projects: [project]),
      );
      Future<void> waitFor(bool Function() check) async {
        final until = DateTime.now().add(const Duration(minutes: 3));
        while (!check() && DateTime.now().isBefore(until)) {
          await tester.pump(const Duration(milliseconds: 100));
          final errors = find.textContaining('Ошибка ·');
          if (errors.evaluate().isNotEmpty) {
            fail(tester.widget<Text>(errors.first).data!);
          }
        }
        expect(check(), isTrue);
      }

      Future<void> tap(Finder what) async {
        await tester.ensureVisible(what);
        await tester.pumpAndSettle();
        if (what.hitTestable().evaluate().isEmpty) {
          final history = find.byType(HistoryScrollbar);
          final scroll = tester.widget<HistoryScrollbar>(history).scroll;
          final delta =
              tester.getCenter(what).dy - tester.getCenter(history).dy;
          scroll.jumpTo(
            (scroll.offset + delta).clamp(0, scroll.position.maxScrollExtent),
          );
          await tester.pumpAndSettle();
        }
        await tester.tap(what);
        await tester.pump();
      }

      await waitFor(() => prefs.connection.model.isNotEmpty);
      expect(story.summary, isNull);
      await tap(find.byTooltip('Сжать контекст'));
      await waitFor(() => story.summary != null);
      await tester.pumpAndSettle();
      final generated = story.summary!.text;
      expect(generated, isNotEmpty);
      expect(story.summary!.end, 3);
      expect(find.text(generated), findsNothing);
      final compactButton = find.widgetWithText(
        OutlinedButton,
        'Сжатый контекст',
      );
      expect(tester.getSize(compactButton).height, lessThanOrEqualTo(34));
      int listSize() => tester
          .widget<HistoryScrollbar>(find.byType(HistoryScrollbar))
          .items
          .numberOfItems;
      expect(listSize(), 6); // hero, date, opener, summary, final two turns
      await tap(find.text('Сжатый контекст'));
      expect(find.text(generated), findsOneWidget);
      await tap(find.text('Показать исходные сообщения'));
      expect(listSize(), 8);
      await tap(find.text('Сжатый контекст'));
      expect(listSize(), 6);
      expect(find.byTooltip('Изменить сводку'), findsNothing);
      await tap(compactButton);
      await tap(find.byTooltip('Изменить сводку'));
      await tester.pumpAndSettle();
      const edited =
          'Смотритель ведёт путника к маяку по берегу. Позывной смотрителя — ЛИПА-517.';
      await tester.enterText(find.byType(TextFormField), edited);
      await tap(find.text('Сохранить'));
      await tester.pumpAndSettle();
      expect(lib.load().single.stories.single.summary!.text, edited);

      // Intercept the clipboard write so the test leaves the desktop clipboard intact.
      final clipboard = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard.add(call.arguments['text'] as String);
        }
        return null;
      });
      try {
        final last = story.turns.last;
        await tap(
          find.descendant(
            of: find.byKey(ObjectKey(last)),
            matching: find.byTooltip('Копировать текст'),
          ),
        );
        await tap(
          find.descendant(
            of: find
                .ancestor(
                  of: find.byTooltip('Изменить сводку'),
                  matching: find.byType(Row),
                )
                .first,
            matching: find.byTooltip('Копировать текст'),
          ),
        );
        expect(clipboard, [last.text, edited]);
      } finally {
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      }
      await tester.enterText(
        find.byType(TextField),
        'Какой позывной у смотрителя? Напиши только его позывной.',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await waitFor(() => story.turns.length == 7);
      expect(story.turns.last.text.toUpperCase(), contains('ЛИПА-517'));
      expect(story.summary!.text, edited);
      expect(story.summary!.end, 3);
      expect(find.byTooltip('Сжать контекст'), findsOneWidget);
      await tap(find.byTooltip('Сжать контекст'));
      await waitFor(() => story.summary!.end == 5);
      await tester.pumpAndSettle();
      expect(find.text('Сжатый контекст'), findsOneWidget);
      final saved = story.summary!.text;
      expect(saved.toUpperCase(), contains('ЛИПА-517'));
      expect(find.text(saved), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        Folio(lib: lib, prefs: lib.loadPrefs(), projects: lib.load()),
      );
      await tester.pumpAndSettle();
      await tap(find.byTooltip('К последнему сообщению'));
      await tester.pumpAndSettle();
      await tap(find.text('Сжатый контекст'));
      expect(find.text(saved), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
