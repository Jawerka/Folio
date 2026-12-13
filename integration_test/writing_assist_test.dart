import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/gestures.dart';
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
    'Write, rewrite, refine and accept a ghost with the desktop keyboard and context menu',
    (t) async {
      final dir = Directory.systemTemp.createTempSync('folio-writing-');
      final lib = Library(dir)..open();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final calls = <List<dynamic>>[];
      Completer<void>? holdSuggestion;
      var suggestions = 0;
      var nextMove = 'Я беру ключ.', failSuggestion = false;
      server.listen((r) async {
        try {
          final body = jsonDecode(await utf8.decoder.bind(r).join());
          final messages = body['messages'] as List;
          calls.add(messages);
          final task = messages.last['content'].toString();
          String result;
          if (task.contains('first person as the player')) {
            suggestions++;
            result = nextMove;
            if (holdSuggestion != null) await holdSuggestion!.future;
            if (failSuggestion) {
              r.response.statusCode = HttpStatus.serviceUnavailable;
              await r.response.close();
              return;
            }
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
        if (holdSuggestion != null && !holdSuggestion!.isCompleted) {
          holdSuggestion!.complete();
        }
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
      final otherScene = lib.newStory(project, 'Вторая сцена', 'Player');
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
      final surface = GlobalKey();
      await t.pumpWidget(
        RepaintBoundary(
          key: surface,
          child: Folio(lib: lib, prefs: prefs, projects: [project, other]),
        ),
      );
      await t.pumpAndSettle();
      Future<void> capture(String name) async {
        const path = String.fromEnvironment('FOLIO_COMPOSER_PREVIEW');
        if (path.isEmpty) return;
        final render =
            surface.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await render.toImage();
        try {
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await File(
            '$path/$name.png',
          ).writeAsBytes(bytes!.buffer.asUint8List());
        } finally {
          image.dispose();
        }
      }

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
      TextEditingController editor() =>
          t.widget<TextField>(input.last).controller!;
      Finder inExpanded(Finder f) =>
          find.descendant(of: find.byType(Scaffold).last, matching: f);
      String? hint() => t.widget<TextField>(input.last).decoration!.hintText;
      final another = find.byTooltip('Generate another move');
      final prev = find.byTooltip('Previous suggestion');
      final next = find.byTooltip('Next suggestion');
      Future<void> startHeld(Finder f) async {
        holdSuggestion = Completer<void>();
        final count = suggestions;
        await t.tap(f);
        await until(() => suggestions > count);
      }

      void releaseHeld() {
        holdSuggestion!.complete();
        holdSuggestion = null;
      }

      Future<void> alt(LogicalKeyboardKey key) async {
        await t.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
        await t.sendKeyEvent(key);
        await t.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
        await t.pumpAndSettle();
      }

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

      expect(find.byTooltip('Writing assistant (Ctrl+Q)'), findsNothing);
      await tap(find.text('Settings'));
      await tap(find.text('Writing assistant'));
      await tap(find.text('Automatic suggestions'));
      await tap(find.widgetWithText(FilledButton, 'Save'));
      expect(lib.loadPrefs().writingTools, isTrue);
      expect(lib.loadPrefs().autoSuggest, isTrue);

      await t.enterText(input, 'Я молчу здесь.');
      editor().selection = const TextSelection(baseOffset: 2, extentOffset: 7);
      final composerRect = t.getRect(input);
      Future<void> ctrlQ() async {
        await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await t.sendKeyEvent(LogicalKeyboardKey.keyQ);
        await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await t.pumpAndSettle();
      }

      await ctrlQ();
      expect(find.byKey(const ValueKey('writing-prompt')), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      await rightClick(5);
      await tap(find.text('Rewrite'));
      final submit = find.byTooltip('Submit writing request');
      expect(find.byType(Dialog), findsNothing);
      expect(find.text('Rewrite'), findsNothing);
      final panel = t.getRect(find.byKey(const ValueKey('writing-prompt')));
      expect(panel.right, closeTo(composerRect.right, 12));
      expect(panel.width, lessThanOrEqualTo(390));
      expect(panel.height, lessThan(90));
      expect(t.getRect(input.last), composerRect);
      expect(t.getCenter(submit).dy, lessThan(t.getTopLeft(input.last).dy));
      await capture('prompt');
      await tap(submit);
      expect(editor().text, 'Я кричу здесь.');
      expect(find.text('1 / 3'), findsOneWidget);
      await tap(next);
      expect(editor().text, 'Я говорю здесь.');
      await tap(find.byTooltip('Writing assistant (Ctrl+Q)'));
      await tap(find.byTooltip('Expand Refinement'));
      await t.enterText(find.byType(TextField).last, 'Тише');
      await tap(find.byTooltip('Collapse field'));
      await tap(submit);
      expect(calls.last.last['content'], contains('говорю'));
      expect(calls.last.last['content'], contains('Тише'));
      expect(editor().text, 'Я шепчу здесь.');
      expect(find.text('4 / 6'), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pumpAndSettle();
      expect(find.text('Tab · accept'), findsNothing);
      await rightClick(2);
      await tap(find.text('Write'));
      await tap(find.byTooltip('Expand Request'));
      await t.enterText(find.byType(TextField).last, 'Опиши находку');
      await tap(find.byTooltip('Collapse field'));
      await tap(submit);
      expect(editor().text, 'Я [ключ]шепчу здесь.');
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(editor().text, 'Я шепчу здесь.');
      final unchanged = editor().text;
      await rightClick(1);
      await tap(find.text('Write'));
      await tap(find.byTooltip('Discard writing changes'));
      expect(editor().text, unchanged);
      await tap(find.byTooltip('Expand Message draft'));
      await ctrlQ();
      expect(inExpanded(submit), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      await tap(inExpanded(find.byTooltip('Writing assistant (Ctrl+Q)')));
      await t.enterText(
        inExpanded(find.widgetWithText(TextField, 'Request')),
        'Добавь находку.',
      );
      await tap(inExpanded(submit));
      expect(editor().text, contains('[ключ]'));
      await tap(find.byTooltip('Collapse field'));
      expect(editor().text, contains('[ключ]'));
      await tap(find.text('Tab · accept'));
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
      await capture('variants');
      final acceptY = t.getCenter(find.text('Tab · accept')).dy;
      expect(
        t.getCenter(find.byTooltip('Writing assistant (Ctrl+Q)')).dy,
        closeTo(acceptY, 3),
      );
      expect(
        t.getCenter(find.byTooltip('Attach an image or video')).dy,
        closeTo(acceptY, 3),
      );
      nextMove = 'Я возвращаю ключ.';
      await tap(another);
      expect(find.text('2 / 2'), findsOneWidget);
      expect(hint(), nextMove);
      expect(editor().text, isEmpty);
      expect(calls.last.last['content'], contains('Я беру ключ.'));
      expect(
        jsonEncode(calls.last.take(calls.last.length - 1).toList()),
        isNot(contains('Я беру ключ.')),
      );
      await tap(another); // An exact repeat must not add another slot.
      expect(find.text('2 / 2'), findsOneWidget);
      failSuggestion = true;
      await tap(another);
      expect(find.text('2 / 2'), findsOneWidget);
      expect(hint(), nextMove);
      failSuggestion = false;
      nextMove = 'Я осматриваю замок.';
      await startHeld(another);
      await t.tap(prev);
      await t.pump();
      expect(hint(), 'Я беру ключ.');
      releaseHeld();
      await until(() => find.text('1 / 3').evaluate().isNotEmpty);
      expect(hint(), 'Я беру ключ.');
      final callsBeforeBrowse = suggestions;
      await tap(next);
      await alt(LogicalKeyboardKey.arrowRight);
      expect(hint(), nextMove);
      await alt(LogicalKeyboardKey.arrowLeft);
      expect(hint(), 'Я возвращаю ключ.');
      expect(suggestions, callsBeforeBrowse);
      await startHeld(another);
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      releaseHeld();
      await t.pumpAndSettle();
      expect(editor().text, 'Я возвращаю ключ.');
      expect(scene.turns.length, 5);
      await tap(find.byTooltip('Send'));
      await until(() => find.text('Tab · accept').evaluate().isNotEmpty);
      await tap(find.byTooltip('Expand Message draft'));
      final expanded = t.widget<TextField>(find.byType(TextField).last);
      expect(t.getSize(input.last).height, greaterThan(250));
      expect(expanded.decoration!.hintText, nextMove);
      expect(inExpanded(find.text('1 / 1')), findsOneWidget);
      nextMove = 'Я жду у двери.';
      await alt(LogicalKeyboardKey.keyR);
      expect(hint(), nextMove);
      await tap(inExpanded(prev));
      expect(hint(), 'Я осматриваю замок.');
      await tap(find.byTooltip('Collapse field'));
      expect(hint(), 'Я осматриваю замок.');
      expect(editor().text, isEmpty);
      await tap(find.byTooltip('Expand Message draft'));
      await tap(inExpanded(next));
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pumpAndSettle();
      expect(editor().text, nextMove);
      await tap(find.byTooltip('Collapse field'));
      expect(editor().text, nextMove);
      expect(scene.turns.length, 7);
      await startHeld(find.byTooltip('Send'));
      await t.enterText(input, 'Мой черновик');
      releaseHeld();
      await t.pumpAndSettle();
      expect(editor().text, 'Мой черновик');
      expect(find.text('Tab · accept'), findsNothing);
      expect(scene.turns.length, 9);
      await tap(find.byTooltip('Send'));
      await until(() => find.text('Tab · accept').evaluate().isNotEmpty);
      await startHeld(another);
      await t.tap(find.byTooltip(otherScene.title));
      await t.pump();
      releaseHeld();
      await t.pumpAndSettle();
      expect(find.text('Tab · accept'), findsNothing);
      await tap(find.byTooltip(scene.title));
      expect(find.text('Tab · accept'), findsNothing);
      expect(editor().text, isEmpty);
      final callsBeforeDisabling = suggestions;
      await tap(find.text('Settings'));
      await tap(find.text('Writing assistant'));
      await tap(find.text('Automatic suggestions'));
      await tap(find.widgetWithText(FilledButton, 'Save'));
      await t.enterText(input, 'Дальше');
      await tap(find.byTooltip('Send'));
      await until(() => scene.turns.length == 13);
      expect(suggestions, callsBeforeDisabling);
      expect(find.byTooltip('Writing assistant (Ctrl+Q)'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );
}
