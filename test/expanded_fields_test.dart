import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio/core/models.dart';
import 'package:folio/core/store.dart';
import 'package:folio/main.dart';
import 'package:folio/ui/card_editor.dart';
import 'package:folio/ui/text_editor.dart';

Future<void> tap(WidgetTester t, Finder f) async {
  await t.ensureVisible(f.first);
  await t.pumpAndSettle();
  await t.tap(f.first);
  await t.pumpAndSettle();
}

Future<void> expandAndEdit(
  WidgetTester t,
  String label,
  String edited, {
  String? expected,
  bool live = false,
}) async {
  await tap(t, find.byTooltip('Expand $label'));
  final full = find.byType(Scaffold).last;
  expect(t.getSize(full), t.view.physicalSize / t.view.devicePixelRatio);
  if (live) await tap(t, find.byTooltip('Edit entire source'));
  final field = find.descendant(of: full, matching: find.byType(TextField));
  if (expected != null) {
    expect(t.widget<TextField>(field).controller!.text, expected);
  }
  await t.enterText(field, edited);
  await tap(t, find.byTooltip('Collapse field'));
}

Future<(Library, Project)> launch(WidgetTester t) async {
  final dir = Directory.systemTemp.createTempSync('folio-fields-');
  final lib = Library(dir)..open();
  addTearDown(() {
    lib.close();
    dir.deleteSync(recursive: true);
  });
  final prefs = Preferences()..language = 'en';
  prefs.connection
    ..autoModel = false
    ..autoContext = false
    ..model = 'fixture';
  final project = lib.seed('Player');
  final scene = project.stories.single;
  scene.turns.addAll([
    Turn('user', 'Arrival'),
    Turn('assistant', 'A letter'),
    Turn('user', 'Read it'),
  ]);
  scene.summary = const StorySummary(2, 'Earlier');
  scene.memory.add(FactBatch(0, 1, ['The lighthouse']));
  lib.saveStory(project, scene);
  await t.pumpWidget(Folio(lib: lib, prefs: prefs, projects: [project]));
  await t.pumpAndSettle();
  return (lib, project);
}

void desktop(WidgetTester t) {
  t.view.physicalSize = const Size(1280, 820);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlutterSecureStorage.setMockInitialValues({});
  testWidgets('Every narrative card field expands, names stay single-line', (
    t,
  ) async {
    desktop(t);
    const labels = {
      'description': 'Description',
      'personality': 'Personality',
      'scenario': 'Scenario',
      'first_mes': 'First message',
      'mes_example': 'Dialogue examples',
      'system_prompt': 'Character instructions',
      'post_history_instructions': 'Post-history instructions',
    };
    final data = {'name': 'Mira', for (final k in labels.keys) k: 'Initial $k'};
    Map<String, dynamic>? result;
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) => Scaffold(
            body: TextButton(
              onPressed: () async {
                final edit = await showDialog<(String, Map<String, dynamic>)>(
                  context: c,
                  builder: (_) => CardEditor(
                    title: 'The archive',
                    data: data,
                    editing: true,
                    ask: (_) async => '',
                  ),
                );
                result = edit?.$2;
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tap(t, find.text('Open'));
    for (final name in ['Character name', 'Adventure title']) {
      expect(
        t.widget<TextField>(find.widgetWithText(TextField, name)).maxLines,
        1,
      );
      expect(find.byTooltip('Expand $name'), findsNothing);
    }
    for (final e in labels.entries) {
      await expandAndEdit(
        t,
        e.value,
        '**${e.key}**\r\n\r\n<u>{{user}}</u>',
        expected: 'Initial ${e.key}',
        live: true,
      );
    }
    await tap(t, find.widgetWithText(FilledButton, 'Save'));
    for (final k in labels.keys) {
      expect(result?[k], '**$k**\r\n\r\n<u>{{user}}</u>');
    }
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'Chat draft, illustration prompt, summary, post and fact use independent editors',
    (t) async {
      desktop(t);
      final (lib, project) = await launch(t);
      final scene = project.stories.single;
      final inline = t.widget<TextField>(find.byType(TextField)).controller!;
      inline.value = const TextEditingValue(
        text: 'A draft',
        selection: TextSelection(baseOffset: 2, extentOffset: 5),
      );
      await tap(t, find.byTooltip('Expand Message draft'));
      final full = find.descendant(
        of: find.byType(Scaffold).last,
        matching: find.byType(TextField),
      );
      final ctrl = t.widget<TextField>(full).controller!;
      expect(ctrl.selection, inline.selection);
      await t.enterText(full, 'Line 1\nLine 2');
      ctrl.selection = const TextSelection.collapsed(offset: 4);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(inline.text, 'Line 1\nLine 2');
      expect(inline.selection.extentOffset, 4);
      expect(scene.turns.length, 4);
      await tap(t, find.byTooltip('Illustrate scene'));
      await expandAndEdit(
        t,
        'Image prompt',
        'Ночной причал\nОтражение луны',
        expected: 'Read it',
      );
      expect(
        t
            .widget<TextField>(find.widgetWithText(TextField, 'Image prompt'))
            .controller!
            .text,
        contains('причал'),
      );
      await tap(t, find.text('Cancel'));
      expect(scene.turns.length, 4);
      await tap(t, find.text('Compressed context'));
      await tap(t, find.byTooltip('Edit summary'));
      await expandAndEdit(
        t,
        'Edit summary',
        '**Past events**\n',
        expected: 'Earlier',
      );
      await tap(t, find.widgetWithText(FilledButton, 'Save'));
      expect(
        lib.load().single.stories.single.summary!.text,
        '**Past events**\n',
      );
      await tap(t, find.byTooltip('Post actions').last);
      await tap(t, find.text('Edit post'));
      await expandAndEdit(
        t,
        'Edit post',
        'Open the envelope\n',
        expected: 'Read it',
      );
      await tap(t, find.widgetWithText(FilledButton, 'Save'));
      expect(
        lib.load().single.stories.single.turns.last.text,
        'Open the envelope\n',
      );
      await tap(t, find.text('Memory').first);
      await tap(t, find.byTooltip('Edit fact'));
      await expandAndEdit(
        t,
        'Edit fact',
        'A lighthouse\nwith a red roof',
        expected: 'The lighthouse',
      );
      await tap(t, find.widgetWithText(FilledButton, 'Save'));
      expect(
        lib.load().single.stories.single.memory.single.facts.single,
        contains('red roof'),
      );
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Documents and both trigger fields expand; titles, filenames and connection fields stay compact',
    (t) async {
      desktop(t);
      final (lib, project) = await launch(t);
      await tap(t, find.byTooltip('New story'));
      expect(
        t
            .widget<TextField>(find.widgetWithText(TextField, 'Story title'))
            .maxLines,
        1,
      );
      expect(find.byTooltip('Expand Story title'), findsNothing);
      await tap(t, find.text('Cancel'));
      await tap(t, find.text('World documents').first);
      await tap(t, find.byTooltip('New document'));
      expect(
        t
            .widget<TextField>(find.widgetWithText(TextField, 'Filename'))
            .maxLines,
        1,
      );
      expect(find.byTooltip('Expand Filename'), findsNothing);
      await tap(t, find.text('Cancel'));
      final document = lib.documents(project).single;
      await tap(t, find.text('world.md'));
      await expandAndEdit(
        t,
        'world.md',
        'Discard',
        expected: document.readAsStringSync(),
      );
      await tap(t, find.text('Cancel'));
      expect(document.readAsStringSync(), isNot('Discard'));
      await tap(t, find.text('world.md'));
      const world = '    leading Markdown code\n\nLast line\n';
      await expandAndEdit(
        t,
        'world.md',
        world,
        expected: document.readAsStringSync(),
      );
      await tap(t, find.widgetWithText(FilledButton, 'Save'));
      expect(document.readAsStringSync(), world);
      await tap(t, find.text('Lore triggers').first);
      await tap(t, find.byTooltip('New trigger'));
      await expandAndEdit(
        t,
        'Keywords, separated by commas',
        'night, lantern',
        expected: '',
      );
      await expandAndEdit(
        t,
        'What to add to context',
        'Keep the\nlantern lit',
        expected: '',
      );
      await tap(t, find.widgetWithText(FilledButton, 'Save'));
      final rule = lib.load().single.lore.last;
      expect(rule.keys, ['night', 'lantern']);
      expect(rule.content, 'Keep the\nlantern lit');
      await tap(t, find.text('Settings'));
      await tap(t, find.text('Connections'));
      for (final label in [
        'API URL',
        'API key',
        'Model',
        'Context budget in tokens',
        'Image server · Forge / WebUI',
      ]) {
        final field = find.widgetWithText(TextField, label);
        expect(t.widget<TextField>(field).maxLines, 1, reason: label);
      }
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(ExpandTextButton),
        ),
        findsNothing,
      );
      expect(t.takeException(), isNull);
    },
  );
}
