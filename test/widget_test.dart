import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio/core/models.dart';
import 'package:folio/core/store.dart';
import 'package:folio/main.dart';

void main() {
  testWidgets('Switch stories, edit world lore and restore settings', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final folder = Directory.systemTemp.createTempSync('folio-widgets-');
    final lib = Library(folder)..open();
    addTearDown(() {
      lib.close();
      folder.deleteSync(recursive: true);
    });
    final prefs = Preferences(), project = lib.seed('Игрок');
    await tester.pumpWidget(Folio(lib: lib, prefs: prefs, projects: [project]));
    await tester.pumpAndSettle();
    expect(find.text('Folio'), findsOneWidget);
    await tester.tap(find.byTooltip('Новая история'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'Зимняя станция');
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(
      lib.load().single.stories.map((s) => s.title),
      contains('Зимняя станция'),
    );
    await tester.tap(find.text('Документы мира').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('world.md'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'Мир под двумя лунами');
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(
      lib.documents(project).single.readAsStringSync(),
      'Мир под двумя лунами',
    );
    await tester.tap(find.text('Триггеры').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Новый триггер'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'луна, месяц');
    await tester.enterText(fields.at(1), 'Белая луна');
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(lib.load().single.lore.last.content, 'Белая луна');
    await tester.tap(find.text('Настройки'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Русский'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('English').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(find.text('World documents'), findsWidgets);
    expect(lib.loadPrefs().language, 'en');
    tester.view.physicalSize = const Size(710, 540);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Navigation'), findsOneWidget);
    await tester.tap(find.byTooltip('Navigation'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Зимняя станция').first);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Attach an image or video'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('Projects with copied story IDs keep separate drafts', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final directory = Directory.systemTemp.createTempSync('folio-duplicate-');
    final lib = Library(directory)..open();
    addTearDown(() {
      lib.close();
      directory.deleteSync(recursive: true);
    });
    final a = lib.create('Alpha', Character({'name': 'A'}), 'Scene', 'User');
    final b = lib.create('Beta', Character({'name': 'B'}), 'Scene', 'User');
    b.stories = [Story(a.stories.first.id, 'Scene', [])];
    await tester.pumpWidget(
      Folio(lib: lib, prefs: Preferences(), projects: [a, b]),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'alpha-only draft');
    await tester.tap(find.text('Alpha').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Beta'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
    await tester.tap(find.text('Beta').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Alpha'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'alpha-only draft',
    );
  });

  testWidgets('Typing and moving the caret preserve the chat reading position', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final directory = Directory.systemTemp.createTempSync('folio-position-'),
        lib = Library(directory)..open();
    addTearDown(() {
      lib.close();
      directory.deleteSync(recursive: true);
    });
    final project = lib.seed('Игрок'), scene = project.stories.single;
    for (var i = 0; i < 50; i++) {
      scene.turns.add(
        Turn('assistant', '${i + 1}. ${'Под звёздами мерцает маяк. ' * 4}'),
      );
    }
    await tester.pumpWidget(
      Folio(lib: lib, prefs: Preferences(), projects: [project]),
    );
    await tester.pumpAndSettle();
    final list = tester.widget<ScrollView>(
          find.byKey(ValueKey('${project.id}/${scene.id}')),
        ),
        reading = list.controller!;
    reading.jumpTo(820);
    await tester.pumpAndSettle();
    final offset = reading.offset;
    expect(offset, closeTo(820, .01));
    await tester.enterText(
      find.byType(TextField),
      'Я открываю дневник.\n\nПервая строка\nВторая строка\nТретья строка\nЧетвёртая строка',
    );
    await tester.pumpAndSettle();
    expect(reading.offset, closeTo(offset, .01));
    final input = tester.widget<TextField>(find.byType(TextField)).controller!;
    input.selection = const TextSelection.collapsed(offset: 0);
    await tester.pumpAndSettle();
    expect(reading.offset, closeTo(offset, .01));
  });
}
