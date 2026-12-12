import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio/core/models.dart';
import 'package:folio/core/store.dart';
import 'package:folio/main.dart';
import 'package:folio/ui/design.dart';

void main() {
  testWidgets(
    'Compact and wide workspaces fit long names at increased text scale',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync('folio-large-type-');
      final library = Library(dir)..open();
      addTearDown(() {
        library.close();
        dir.deleteSync(recursive: true);
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });
      final longName = List.filled(6, 'The midnight observatory').join(' ');
      final project = library.create(
        longName,
        Character({'name': longName, 'first_mes': 'Welcome.'}),
        longName,
        'Reader',
      );
      final prefs = Preferences()
        ..language = 'en'
        ..font = 24;
      prefs.connection.autoModel = false;
      prefs.connection.autoContext = false;
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.65;
      tester.view.physicalSize = const Size(685, 492);
      await tester.pumpWidget(
        Folio(lib: library, prefs: prefs, projects: [project]),
      );
      await tester.pumpAndSettle();
      for (final width in [685.0, 900.0, 1160.0]) {
        tester.view.physicalSize = Size(width, 492);
        await tester.pumpAndSettle();
        for (final label in [
          'World documents',
          'Lore triggers',
          'Gallery',
          'Memory',
          longName,
        ]) {
          if (width < 900) {
            await tester.tap(find.byTooltip('Navigation'));
            await tester.pumpAndSettle();
          }
          final item = find
              .descendant(of: find.byType(NavItem), matching: find.text(label))
              .first;
          await tester.ensureVisible(item);
          await tester.pumpAndSettle();
          await tester.tap(item);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
      }
    },
  );
  testWidgets(
    'Press feedback preserves layout and follows the reduced motion setting',
    (tester) async {
      var taps = 0;
      Future<void> render(bool reduce) => tester.pumpWidget(
        MaterialApp(
          theme: studioTheme(Brightness.dark),
          home: Scaffold(
            body: MediaQuery(
              data: MediaQueryData(disableAnimations: reduce),
              child: Center(
                child: ToolIcon(Icons.edit_outlined, 'Edit', () => taps++),
              ),
            ),
          ),
        ),
      );
      final control = find.byType(ToolIcon);
      final animation = find.descendant(
        of: control,
        matching: find.byType(TweenAnimationBuilder<double>),
      );
      await render(false);
      final bounds = tester.getRect(control);
      final press = await tester.startGesture(bounds.center);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        tester.widget<TweenAnimationBuilder<double>>(animation).tween.end,
        1,
      );
      expect(tester.getRect(control), bounds);
      await press.up();
      await tester.pumpAndSettle();
      expect(taps, 1);
      expect(
        tester.widget<TweenAnimationBuilder<double>>(animation).tween.end,
        0,
      );
      await render(true);
      await tester.tap(control);
      await tester.pumpAndSettle();
      expect(animation, findsNothing);
      expect(taps, 2);
      expect(tester.getRect(control), bounds);
    },
  );
  test('Overlay text and icons have accessible contrast in both themes', () {
    double contrast(Color a, Color b) {
      final values = [a.computeLuminance(), b.computeLuminance()]..sort();
      return (values.last + .05) / (values.first + .05);
    }

    for (final mode in Brightness.values) {
      final theme = studioTheme(mode),
          notice = theme.snackBarTheme,
          tip = theme.tooltipTheme;
      final surface = notice.backgroundColor!;
      expect(ThemeData.estimateBrightnessForColor(surface), mode);
      expect(
        contrast(surface, notice.contentTextStyle!.color!),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(surface, notice.closeIconColor!),
        greaterThanOrEqualTo(3),
      );
      final tooltipSurface = (tip.decoration! as ShapeDecoration).color!;
      expect(ThemeData.estimateBrightnessForColor(tooltipSurface), mode);
      expect(
        contrast(tooltipSurface, tip.textStyle!.color!),
        greaterThanOrEqualTo(4.5),
      );
    }
  });
}
