import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio/core/models.dart';
import 'package:folio/core/store.dart';
import 'package:folio/main.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;

class _CardPicker extends FileSelectorPlatform {
  _CardPicker(this.path);
  final String path;
  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async => XFile(path);
  @override
  Future<List<XFile>> openFiles({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async => [XFile(path)];
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  FlutterSecureStorage.setMockInitialValues({});
  testWidgets(
    'Edit world documents and triggers, inspect overlays, import a card and change appearance',
    (tester) async {
      final folder = Directory.systemTemp.createTempSync(
        'folio-interface-test-',
      );
      final lib = Library(folder)..open();
      final project = lib.seed('Игрок');
      final scene = project.stories.single;
      scene.memory.add(FactBatch(0, 1, ['На небе две луны.']));
      final picture = Attachment('atlas.jpg', 'Карта неба');
      final source = await rootBundle.load('assets/observatory.jpg');
      final pictureFile = lib.media(project, picture)
        ..writeAsBytesSync(
          source.buffer.asUint8List(source.offsetInBytes, source.lengthInBytes),
        );
      scene.turns.first.files.add(picture);
      lib.saveStory(project, scene);
      final prefs = Preferences();
      prefs.connection.autoModel = false;
      prefs.connection.autoContext = false;
      prefs.connection.model = 'audit-model';
      final boundary = GlobalKey();
      final size = ValueNotifier<Size?>(null);
      final previousPicker = FileSelectorPlatform.instance;
      tester.testTextInput.register();
      addTearDown(tester.testTextInput.unregister);
      addTearDown(() {
        FileSelectorPlatform.instance = previousPicker;
        lib.close();
        folder.deleteSync(recursive: true);
        size.dispose();
      });
      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder.first);
        await tester.pumpAndSettle();
        await tester.tap(finder.first);
        await tester.pumpAndSettle();
      }

      Future<void> waitFor(Finder finder) async {
        final end = DateTime.now().add(const Duration(seconds: 15));
        while (finder.evaluate().isEmpty && DateTime.now().isBefore(end)) {
          await tester.pump(const Duration(milliseconds: 80));
        }
        expect(finder, findsWidgets);
        await tester.pumpAndSettle();
      }

      Future<void> capture(String name) async {
        const output = String.fromEnvironment('FOLIO_AUDIT_DIR');
        if (output.isEmpty) return;
        final node =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await node.toImage();
        try {
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          File(
            p.join(output, '$name.png'),
          ).writeAsBytesSync(bytes!.buffer.asUint8List());
        } finally {
          image.dispose();
        }
      }

      await tester.pumpWidget(
        ValueListenableBuilder<Size?>(
          valueListenable: size,
          builder: (_, extent, child) => Align(
            child: SizedBox.fromSize(size: extent, child: child),
          ),
          child: RepaintBoundary(
            key: boundary,
            child: Folio(lib: lib, prefs: prefs, projects: [project]),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => null,
      );
      try {
        await tap(find.byTooltip('Копировать текст'));
        expect(find.text('Текст скопирован'), findsOneWidget);
        final bar = find.byType(SnackBar);
        final theme = Theme.of(tester.element(bar)).snackBarTheme;
        expect(theme.backgroundColor!.computeLuminance(), lessThan(.1));
        expect(
          (theme.contentTextStyle!.color!.computeLuminance() + .05) /
              (theme.backgroundColor!.computeLuminance() + .05),
          greaterThanOrEqualTo(4.5),
        );
        await capture('notification-dark');
        await tap(find.descendant(of: bar, matching: find.byType(IconButton)));
        expect(bar, findsNothing);
      } finally {
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      }
      await tap(find.byTooltip('Переименовать историю'));
      await tester.enterText(find.byType(TextFormField), 'Путевой журнал');
      await tap(find.text('Сохранить'));
      expect(lib.load().single.stories.single.title, 'Путевой журнал');
      FileSelectorPlatform.instance = _CardPicker(pictureFile.path);
      await tap(find.byTooltip('Прикрепить изображение или видео'));
      await waitFor(find.widgetWithText(InputChip, 'atlas.jpg'));
      final chip = find.byType(InputChip);
      await tap(
        find.descendant(
          of: chip,
          matching: find.byTooltip(
            MaterialLocalizations.of(tester.element(chip)).deleteButtonTooltip,
          ),
        ),
      );
      expect(chip, findsNothing);
      await tap(find.text('Галерея'));
      await tap(find.text('Карта неба'));
      expect(find.byType(InteractiveViewer), findsOneWidget);
      await tap(find.byTooltip('Закрыть'));
      await tap(find.text('Память'));
      await tap(find.byTooltip('Исправить факт'));
      await tester.enterText(find.byType(TextFormField), 'На небе три луны.');
      await tap(find.text('Сохранить'));
      expect(lib.load().single.stories.single.memory.first.facts, [
        'На небе три луны.',
      ]);
      await tap(find.text('Документы мира'));
      await tap(find.byTooltip('Новый документ'));
      final input = find.byType(TextFormField);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('Заполните это поле'), findsOneWidget);
      for (final (name, error) in [
        ('world.md', 'Файл уже существует'),
        ('CON', 'Недопустимое имя файла'),
      ]) {
        await tester.enterText(input, name);
        await tester.pumpAndSettle();
        expect(tester.state<FormFieldState<String>>(input).value, name);
        await tap(find.text('Сохранить'));
        expect(
          find.text(error),
          findsOneWidget,
          reason:
              'Filename $name: ${find.descendant(of: find.byType(AlertDialog), matching: find.byType(Text)).evaluate().map((e) => (e.widget as Text).data)}',
        );
      }
      await tester.enterText(input, 'Атлас');
      await tap(find.text('Сохранить'));
      await tester.enterText(input, 'Остров под тремя лунами');
      await tap(find.text('Сохранить'));
      await tap(find.text('Атлас.md'));
      expect(find.text('Остров под тремя лунами'), findsOneWidget);
      await tap(find.text('Отмена'));
      await tap(find.text('Триггеры'));
      await tap(find.byTooltip('Новый триггер'));
      await tap(find.byType(SwitchListTile));
      await tester.enterText(
        find.byType(TextFormField).last,
        'У маяка три фонаря.',
      );
      await tap(find.text('Сохранить'));
      final ruleRow = find
          .ancestor(
            of: find.text('У маяка три фонаря.'),
            matching: find.byType(Row),
          )
          .first;
      await tap(find.descendant(of: ruleRow, matching: find.byType(Checkbox)));
      expect(lib.load().single.lore.last.enabled, isFalse);
      await tap(
        find.descendant(of: ruleRow, matching: find.byTooltip('Действия')),
      );
      await tap(find.text('Удалить'));
      expect(find.textContaining('У маяка три фонаря.').last, findsOneWidget);
      await tap(find.text('Отмена'));
      await tap(
        find.descendant(of: ruleRow, matching: find.byTooltip('Действия')),
      );
      await tap(find.text('Удалить'));
      await tap(find.widgetWithText(FilledButton, 'Удалить'));
      expect(
        lib.load().single.lore.any(
          (entry) => entry.content == 'У маяка три фонаря.',
        ),
        isFalse,
      );

      const personality =
          '## Характер\n\n**Наблюдательный** архивариус.\n\nПомнит <i>каждую</i> встречу с {{user}}.';
      final archive = Archive()
        ..addFile(
          ArchiveFile.bytes(
            'Demo/Archivist.json',
            utf8.encode(
              jsonEncode({
                'name': 'Архивариус',
                'personality': personality,
                'first_mes': 'Добрый вечер.',
              }),
            ),
          ),
        );
      final file = File(p.join(folder.path, 'cards.zip'))
        ..writeAsBytesSync(ZipEncoder().encode(archive));
      FileSelectorPlatform.instance = _CardPicker(file.path);
      await tap(find.text(project.title));
      await tap(find.text('Импорт карточки'));
      await waitFor(find.text('Карточки в архиве'));
      final search = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(search, 'zzz');
      await tester.pumpAndSettle();
      expect(find.text('Карточки не найдены'), findsOneWidget);
      await tester.enterText(search, 'arch');
      await tester.pumpAndSettle();
      await tap(find.text('Archivist'));
      await waitFor(find.text('Новое приключение'));
      await tap(find.byTooltip('Развернуть поле «Характер»'));
      await capture('card-field');
      await tap(find.byTooltip('Редактировать весь исходник'));
      final expandedText = find.descendant(
        of: find.byType(Scaffold).last,
        matching: find.byType(TextField),
      );
      expect(
        tester.widget<TextField>(expandedText).controller!.text,
        personality,
      );
      await tester.enterText(expandedText, '$personality\n\nНе любит шум.');
      await tap(find.byTooltip('Свернуть поле'));
      await tap(find.text('Создать'));
      final imported = lib.load().singleWhere(
        (pr) => pr.character.name == 'Архивариус',
      );
      expect(
        imported.character.data['personality'],
        '$personality\n\nНе любит шум.',
      );

      final export = File(p.join(folder.path, 'Старый маяк.jsonl'))
        ..writeAsStringSync(
          [
            '{"user_name":"unused","character_name":"unused","chat_metadata":{}}',
            '{"is_user":true,"name":"Игрок","mes":"Я у маяка."}',
            '{"is_user":false,"name":"Смотритель","mes":"Вижу огни."}',
          ].join('\n'),
        );
      FileSelectorPlatform.instance = _CardPicker(export.path);
      await tap(find.byTooltip('Импорт чата SillyTavern'));
      await waitFor(find.text('Импортировать'));
      await tap(find.text('Отмена'));
      expect(
        lib
            .load()
            .expand((p) => p.stories)
            .where((s) => s.title == 'Старый маяк'),
        isEmpty,
      );
      await tap(find.byTooltip('Импорт чата SillyTavern'));
      await waitFor(find.text('Импортировать'));
      await tap(find.text('Импортировать'));
      final migrated = lib
          .load()
          .singleWhere((p) => p.id == imported.id)
          .stories
          .last;
      expect(migrated.title, 'Старый маяк');
      expect(migrated.turns.map((t) => t.text), ['Я у маяка.', 'Вижу огни.']);
      expect(find.text('Смотритель'), findsOneWidget);
      expect(
        lib.load().singleWhere((p) => p.id == project.id).stories.length,
        1,
      );
      const png = String.fromEnvironment('FOLIO_TEST_CARD');
      if (png.isNotEmpty) {
        FileSelectorPlatform.instance = _CardPicker(png);
        await tap(find.text(imported.title));
        await tap(find.text('Импорт карточки'));
        await waitFor(find.text('Новое приключение'));
        await tap(find.byTooltip('Развернуть поле «Описание»'));
        await tap(find.byTooltip('Редактировать весь исходник'));
        final source = find.descendant(
          of: find.byType(Scaffold).last,
          matching: find.byType(TextField),
        );
        expect(
          tester.widget<TextField>(source).controller!.text.trim(),
          isNotEmpty,
        );
        await tap(find.byTooltip('Свернуть поле'));
        await tap(find.text('Отмена'));
      }

      size.value = const Size(700, 530);
      await tester.pumpAndSettle();
      await tap(find.byTooltip('Досье приключения'));
      await capture('compact-dossier');
      await tap(find.byTooltip('Закрыть досье'));
      await tap(find.byTooltip('Досье приключения'));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(
        tester
            .state<ScaffoldState>(find.byType(Scaffold).first)
            .isEndDrawerOpen,
        isFalse,
      );
      await tap(find.byTooltip('Навигация'));
      await tap(find.text('Настройки'));
      await capture('settings-dark');
      await tap(find.text('Тёмная'));
      await tap(find.text('Светлая').last);
      await tap(find.text('Сохранить'));
      expect(lib.loadPrefs().theme, 'light');
      final scaffold = find.byType(Scaffold).first;
      expect(Theme.of(tester.element(scaffold)).brightness, Brightness.light);
      await capture('compact-light');
      expect(tester.takeException(), isNull);
    },
  );
}
