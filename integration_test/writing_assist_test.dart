import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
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
    'Write, rewrite, refine and accept a ghost with the desktop keyboard and context menu',
    (t) async {
      final dir = Directory.systemTemp.createTempSync('folio-writing-');
      final lib = Library(dir)..open();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final calls = <List<dynamic>>[];
      final lateGhost = Completer<void>();
      var suggestions = 0;
      server.listen((r) async {
        try {
          final body = jsonDecode(await utf8.decoder.bind(r).join());
          final messages = body['messages'] as List;
          calls.add(messages);
          final task = messages.last['content'].toString();
          String result;
          if (task.contains('first person as the player')) {
            suggestions++;
            if (suggestions > 2) await lateGhost.future;
            result = 'Я беру ключ.';
          } else if (task.contains('Propose three distinct')) {
            final refined = task.contains('revise_this_version');
            result = jsonEncode({
              'items': refined
                  ? ['шепчу', 'прошу', 'зову']
                  : ['кричу', 'говорю', 'отвечаю'],
            });
          } else if (task.contains('for insertion at the cursor')) {
            result = jsonEncode({
              'items': ['[ключ]'],
            });
          } else {
            result = 'NPC ответил и дал ключ.';
          }
          r.response.headers.contentType = ContentType(
            'text',
            'event-stream',
            charset: 'utf-8',
          );
          r.response.write(
            'data: ${jsonEncode({
              'choices': [
                {
                  'delta': {'content': result},
                  'finish_reason': 'stop',
                },
              ],
            })}\n\ndata: [DONE]\n\n',
          );
          await r.response.close();
        } on IOException {
          /* the player can dismiss pending suggestions */
        }
      });
      addTearDown(() async {
        if (!lateGhost.isCompleted) lateGhost.complete();
        await server.close(force: true);
        lib.close();
        dir.deleteSync(recursive: true);
      });
      final prefs = Preferences()..language = 'en';
      prefs.connection
        ..url = 'http://127.0.0.1:${server.port}/v1'
        ..autoModel = false
        ..autoContext = false
        ..model = 'test';
      final project = lib.seed('Player');
      final scene = project.stories.single;
      final player = PlayerPersona('mira', 'Мира', 'BACKSTORY-947');
      lib.savePersonas(
        PersonaBook(
          [...lib.personas.profiles, player],
          lib.personas.originalId,
          player.id,
        ),
      );
      lib.bindPlayer(project, scene, player);
      final other = lib.create(
        'Elsewhere',
        Character({'name': 'UNRELATED-SECRET'}),
        'Other story',
        'Player',
      );
      lib.documents(project).single.writeAsStringSync('WORLD-947');
      scene.turns.add(Turn('user', 'EARLY-947', author: 'Мира'));
      scene.turns.add(Turn('assistant', 'LATER-947'));
      project.memoryEvery = 0;
      t.testTextInput.register();
      addTearDown(t.testTextInput.unregister);
      await t.pumpWidget(
        Folio(lib: lib, prefs: prefs, projects: [project, other]),
      );
      await t.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await t.ensureVisible(f.first);
        await t.pumpAndSettle();
        await t.tap(f.first);
        await t.pumpAndSettle();
      }

      Future<void> until(bool Function() check) async {
        final end = DateTime.now().add(const Duration(seconds: 15));
        while (!check() && DateTime.now().isBefore(end)) {
          await t.pump(const Duration(milliseconds: 35));
        }
        expect(check(), isTrue);
      }

      final input = find.byType(TextField);
      TextEditingController editor() => t.widget<TextField>(input).controller!;
      Future<void> rightClick(int offset) async {
        final e = t.state<EditableTextState>(find.byType(EditableText).last);
        final render = e.renderEditable;
        final point = render.localToGlobal(
          render.getLocalRectForCaret(TextPosition(offset: offset)).center,
        );
        await t.tapAt(
          point,
          buttons: kSecondaryMouseButton,
          kind: PointerDeviceKind.mouse,
        );
        await t.pumpAndSettle();
      }

      expect(find.byTooltip('Writing assistant'), findsNothing);
      await tap(find.text('Settings'));
      await tap(find.text('Writing assistant'));
      await tap(find.text('Automatic suggestions'));
      await tap(find.widgetWithText(FilledButton, 'Save'));
      expect(lib.loadPrefs().writingTools, isTrue);
      expect(lib.loadPrefs().autoSuggest, isTrue);

      await t.enterText(input, 'Я молчу здесь.');
      editor().selection = const TextSelection(baseOffset: 2, extentOffset: 7);
      await rightClick(5);
      await tap(find.text('Rewrite'));
      await until(() => find.text('говорю').evaluate().isNotEmpty);
      await tap(find.text('говорю'));
      await tap(find.byTooltip('Expand Refinement'));
      await t.enterText(find.byType(TextField).last, 'Тише');
      await tap(find.byTooltip('Collapse field'));
      await tap(find.text('Try again'));
      await until(() => find.text('шепчу').evaluate().isNotEmpty);
      expect(calls.last.last['content'], contains('говорю'));
      expect(calls.last.last['content'], contains('Тише'));
      await tap(find.text('Replace'));
      expect(editor().text, 'Я шепчу здесь.');
      await rightClick(2);
      await tap(find.text('Write'));
      await tap(find.byTooltip('Expand Request'));
      await t.enterText(find.byType(TextField).last, 'Опиши находку');
      await tap(find.byTooltip('Collapse field'));
      await tap(find.text('Generate'));
      await until(() => find.text('Insert').evaluate().isNotEmpty);
      await tap(find.text('Insert'));
      expect(editor().text, 'Я [ключ]шепчу здесь.');
      final unchanged = editor().text;
      await rightClick(1);
      await tap(find.text('Write'));
      await tap(find.text('Cancel'));
      expect(editor().text, unchanged);
      expect(scene.turns.length, 3);
      for (final m in calls) {
        final sent = jsonEncode(m);
        for (final token in [
          'BACKSTORY-947',
          'WORLD-947',
          'EARLY-947',
          'LATER-947',
        ]) {
          expect(sent, contains(token));
        }
        expect(sent, isNot(contains('UNRELATED-SECRET')));
      }
      await tap(find.byTooltip('Send'));
      await until(() => find.text('Tab · accept').evaluate().isNotEmpty);
      expect(editor().text, isEmpty);
      expect(scene.turns.length, 5);
      expect(t.widget<TextField>(input).decoration!.hintText, 'Я беру ключ.');
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pumpAndSettle();
      expect(editor().text, 'Я беру ключ.');
      expect(scene.turns.length, 5);
      await tap(find.byTooltip('Send'));
      await until(() => find.text('Tab · accept').evaluate().isNotEmpty);
      await tap(find.byTooltip('Expand Message draft'));
      final expanded = t.widget<TextField>(find.byType(TextField).last);
      expect(expanded.decoration!.hintText, 'Я беру ключ.');
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pumpAndSettle();
      expect(expanded.controller!.text, 'Я беру ключ.');
      await tap(find.byTooltip('Collapse field'));
      expect(editor().text, 'Я беру ключ.');
      expect(scene.turns.length, 7);
      await tap(find.byTooltip('Send'));
      await until(() => suggestions == 3);
      await t.enterText(input, 'Мой черновик');
      lateGhost.complete();
      await t.pumpAndSettle();
      expect(editor().text, 'Мой черновик');
      expect(find.text('Tab · accept'), findsNothing);
      expect(scene.turns.length, 9);
      await tap(find.text('Settings'));
      await tap(find.text('Writing assistant'));
      await tap(find.text('Automatic suggestions'));
      await tap(find.widgetWithText(FilledButton, 'Save'));
      await tap(find.byTooltip('Send'));
      await until(() => scene.turns.length == 11);
      expect(suggestions, 3);
      expect(find.byTooltip('Writing assistant'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );
}
