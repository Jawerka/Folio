import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:integration_test/integration_test.dart';
import 'package:folio/core/models.dart';
import 'package:folio/core/store.dart';
import 'package:folio/main.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  FlutterSecureStorage.setMockInitialValues({});
  testWidgets(
    'Anchor the start of one reply and preserve a manual reading position',
    (t) async {
      final dir = Directory.systemTemp.createTempSync('folio-reading-');
      final lib = Library(dir)..open();
      final project = lib.seed('Игрок')..memoryEvery = 0;
      final story = project.stories.single;
      for (var i = 0; i < 30; i++) {
        story.turns.add(
          Turn(i.isEven ? 'user' : 'assistant', 'Пост $i в старой истории.'),
        );
      }
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final requests = StreamIterator(server);
      addTearDown(() async {
        await requests.cancel();
        await server.close(force: true);
        lib.close();
        dir.deleteSync(recursive: true);
      });
      final prefs = Preferences();
      prefs.connection
        ..url = 'http://127.0.0.1:${server.port}/v1'
        ..autoContext = false
        ..autoModel = false
        ..model = 'scroll-test';
      await t.pumpWidget(Folio(lib: lib, prefs: prefs, projects: [project]));
      await t.pumpAndSettle();
      final history = find.byKey(ValueKey('${project.id}/${story.id}'));
      final scroll = t.widget<ScrollView>(history).controller!;
      final viewport = t.getRect(history);
      Future<HttpResponse> send() async {
        final count = story.turns.length;
        await t.tap(find.byType(TextField));
        await t.enterText(find.byType(TextField), 'Продолжай');
        await t.sendKeyEvent(LogicalKeyboardKey.enter);
        await t.pump();
        expect(
          story.turns.length,
          count + 1,
          reason: 'Enter submits the new turn',
        );
        expect(
          await requests.moveNext().timeout(const Duration(seconds: 10)),
          isTrue,
        );
        final request = requests.current;
        await request.drain<void>();
        return request.response
          ..bufferOutput = false
          ..headers.contentType = ContentType(
            'text',
            'event-stream',
            charset: 'utf-8',
          );
      }

      Future<void> token(HttpResponse response, String text) async {
        response.write(
          'data: ${jsonEncode({
            'choices': [
              {
                'delta': {'content': text},
              },
            ],
          })}\n\n',
        );
        await response.flush();
        await t.pump(const Duration(milliseconds: 80));
        await t.pump();
      }

      Future<void> finish(HttpResponse response) async {
        response.write('data: [DONE]\n\n');
        await response.close();
        final deadline = DateTime.now().add(const Duration(seconds: 10));
        while (story.turns.last.role != 'assistant' &&
            DateTime.now().isBefore(deadline)) {
          await t.pump(const Duration(milliseconds: 50));
        }
        expect(
          story.turns.last.role,
          'assistant',
          reason: 'The complete streamed reply was saved.',
        );
        await t.pumpAndSettle();
      }

      await t.tap(find.byTooltip('К последнему сообщению'));
      await t.pumpAndSettle();
      final response = await send();
      await token(response, 'Начало длинного ответа.');
      final first = find
          .text('Начало длинного ответа.', findRichText: true)
          .first;
      expect(
        t.getTopLeft(first).dy,
        inInclusiveRange(viewport.top, viewport.top + 95),
      );
      final start = scroll.offset;
      await token(
        response,
        '\n\n${'Дорога к маяку скрывается в тумане. ' * 150}',
      );
      expect(scroll.offset, closeTo(start, 1));
      expect(scroll.position.extentAfter, greaterThan(140));
      await t.sendEventToBinding(
        PointerScrollEvent(
          kind: PointerDeviceKind.mouse,
          position: viewport.center,
          scrollDelta: const Offset(0, -250),
        ),
      );
      await t.pump();
      final reading = scroll.offset;
      expect(reading, lessThan(start));
      await t.tap(find.text(story.title).first);
      await t.pump();
      expect(scroll.offset, closeTo(reading, 1));
      await token(response, '\n\nПоследний абзац.');
      await finish(response);
      expect(scroll.offset, closeTo(reading, 1));
      final next = await send();
      await token(next, 'Новый ответ.');
      await finish(next);
      expect(scroll.offset, closeTo(reading, 1));
      expect(story.turns.last.text, 'Новый ответ.');
    },
  );
  testWidgets('Scroll a long conversation with the wheel and scrollbar thumb', (
    tester,
  ) async {
    final folder = Directory.systemTemp.createTempSync('folio-scroll-');
    final library = Library(folder)..open();
    addTearDown(() {
      library.close();
      folder.deleteSync(recursive: true);
    });
    final project = library.seed('Игрок'), story = project.stories.single;
    final picture = Attachment('test.jpg', 'Обсерватория');
    final bytes = await rootBundle.load('assets/observatory.jpg');
    await library
        .media(project, picture)
        .writeAsBytes(
          bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
        );
    for (var i = 0; i < 160; i++) {
      story.turns.add(
        Turn(
          i.isEven ? 'user' : 'assistant',
          'Реплика $i. ${'Туман поднимается над рекой. ' * ((i ~/ 12).isEven ? 1 : 50)}',
          files: i % 9 == 0 ? [picture] : [],
        ),
      );
    }
    final width = ValueNotifier<double?>(null);
    addTearDown(width.dispose);
    await tester.pumpWidget(
      ValueListenableBuilder<double?>(
        valueListenable: width,
        builder: (_, size, child) => Align(
          child: SizedBox(width: size, child: child),
        ),
        child: Folio(lib: library, prefs: Preferences(), projects: [project]),
      ),
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 16));
    final history = find.byKey(ValueKey('${project.id}/${story.id}'));
    final controller = tester.widget<ScrollView>(history).controller!;
    final viewport = tester.getRect(history);
    final initialExtent = controller.position.maxScrollExtent;
    final bar = find
        .ancestor(of: history, matching: find.byType(RawScrollbar))
        .first;
    expect(tester.widget<RawScrollbar>(bar).interactive, isTrue);
    final painted = find
        .descendant(
          of: bar,
          matching: find.byWidgetPredicate(
            (w) => w is CustomPaint && w.foregroundPainter is ScrollbarPainter,
          ),
        )
        .first;
    double thumbOffset() =>
        (tester.widget<CustomPaint>(painted).foregroundPainter!
                as ScrollbarPainter)
            .getThumbScrollOffset();
    Future<void> wheel(double delta, {int milliseconds = 32}) async {
      await tester.sendEventToBinding(
        PointerScrollEvent(
          kind: PointerDeviceKind.mouse,
          position: viewport.center,
          scrollDelta: Offset(0, delta),
        ),
      );
      await tester.pump(Duration(milliseconds: milliseconds));
    }

    for (final delta in [150.0, 180.0, 350.0, 230.0, -180.0, -160.0]) {
      final before = controller.offset;
      await wheel(delta);
      expect(
        controller.offset,
        closeTo(before + delta, 1),
        reason:
            'Wheel movement should survive the layout of newly visible posts',
      );
      expect(
        controller.position.maxScrollExtent,
        closeTo(initialExtent, 0.1),
        reason:
            'Moving the wheel must not change the length of an unchanged story',
      );
    }

    await wheel(-controller.offset);
    expect(controller.offset, closeTo(0, 1));
    final top = viewport.topRight + const Offset(-4, 15);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: top);
    await mouse.moveTo(top);
    await tester.pump(const Duration(milliseconds: 150));
    await mouse.down(top);
    await tester.pump();
    Turn? anchor;
    double? anchorY;
    for (final fraction in [.18, .45, .8, .25]) {
      final distance = viewport.height * fraction;
      await mouse.moveTo(top + Offset(0, distance));
      await tester.pump();
      expect(
        thumbOffset(),
        closeTo(distance, 1),
        reason: 'Painted thumb should follow the held pointer',
      );
      expect(controller.position.maxScrollExtent, closeTo(initialExtent, 0.1));
      if (fraction == .45) {
        anchor = story.turns.firstWhere((turn) {
          final row = find.byKey(ObjectKey(turn));
          return row.evaluate().isNotEmpty &&
              tester.getRect(row).contains(viewport.center);
        });
        anchorY = tester.getTopLeft(find.byKey(ObjectKey(anchor))).dy;
      }
    }
    await mouse.moveTo(top + Offset(0, viewport.height * .45));
    await tester.pump();
    expect(
      tester.getTopLeft(find.byKey(ObjectKey(anchor))).dy,
      closeTo(anchorY!, 1),
    );
    final dragged = controller.offset;
    expect(dragged, greaterThan(viewport.height));
    await mouse.moveBy(Offset(0, -viewport.height / 8));
    await tester.pump();
    expect(controller.offset, lessThan(dragged));
    expect(controller.offset, greaterThan(0));
    await mouse.up();
    await mouse.removePointer();
    await tester.pumpAndSettle();

    final reading = controller.offset;
    await tester.enterText(
      find.byType(TextField),
      'Первая строка\nВторая строка\nТретья',
    );
    await tester.pumpAndSettle();
    expect(controller.offset, closeTo(reading, 1));
    await wheel(150);
    expect(controller.offset, closeTo(reading + 150, 1));
    await tester.tap(find.byTooltip('К последнему сообщению'));
    await tester.pumpAndSettle();
    expect(controller.position.extentAfter, closeTo(0, .1));
    expect(
      find.byKey(ObjectKey(story.turns.last)).hitTestable(),
      findsOneWidget,
    );
    width.value = 620;
    await tester.pumpAndSettle(const Duration(milliseconds: 16));
    final resizedExtent = controller.position.maxScrollExtent;
    expect(resizedExtent, isNot(closeTo(initialExtent, 1)));
    expect(tester.widget<RawScrollbar>(bar).interactive, isTrue);
    await wheel(-400);
    expect(controller.position.maxScrollExtent, closeTo(resizedExtent, .1));
    if (const bool.fromEnvironment('FOLIO_PROFILE_SCROLL')) {
      await binding.watchPerformance(() async {
        for (var i = 0; i < 120; i++) {
          await wheel(-65, milliseconds: 16);
        }
      }, reportKey: 'chatScroll');
    }
  });
}
