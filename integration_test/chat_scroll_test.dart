import 'dart:io';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:folio/core/models.dart';
import 'package:folio/core/store.dart';
import 'package:folio/main.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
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
