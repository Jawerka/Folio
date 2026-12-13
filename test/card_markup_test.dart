import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio/ui/card_editor.dart';
import 'package:folio/ui/text_editor.dart';
import 'package:html/parser.dart' as html;

void main() {
  test(
    'Mixed Markdown and HTML preview preserves literal code and character macros',
    () {
      final doc = html.parseFragment(
        cardPreviewHtml(
          '# Лира\n\n**Имя** <u>{{user}}</u> &amp; {{char}}\n\n- Ветер\n- Дождь\n\n`<b>код</b>`\n\n<START>\n\n<img src="x" alt="Атлас">',
        ),
      );
      expect(doc.querySelector('h1')!.text, 'Лира');
      expect(doc.querySelector('strong')!.text, 'Имя');
      expect(doc.querySelector('u')!.text, '{{user}}');
      expect(doc.querySelectorAll('li'), hasLength(2));
      expect(doc.querySelector('code')!.text, '<b>код</b>');
      expect(doc.text, contains('<START>'));
      expect(doc.text, contains('Атлас'));
      expect(doc.querySelector('img'), isNull);
    },
  );
  testWidgets(
    'A card field edits one paragraph, expands to the window and round-trips the exact draft',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const raw = 'Первый **абзац**.\r\n\r\nВторой <b>{{user}}</b>.';
      const changed = 'Новый *абзац* для {{char}}.';
      final data = {'name': 'Мира', 'description': raw};
      Map<String, dynamic>? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (c) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  final edit = await showDialog<(String, Map<String, dynamic>)>(
                    context: c,
                    builder: (_) => CardEditor(
                      title: 'Причал',
                      data: data,
                      editing: false,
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
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f.first);
        await tester.pumpAndSettle();
        await tester.tap(f.first);
        await tester.pumpAndSettle();
      }

      await tap(find.text('Open'));
      expect(tester.getSize(find.byType(Dialog)).width, greaterThan(900));
      await tap(find.byTooltip('Expand Description'));
      expect(tester.getSize(find.byType(Scaffold).last), const Size(1280, 820));
      final full = find.byType(Scaffold).last;
      final blocks = find.descendant(
        of: full,
        matching: find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.label == 'Edit Description',
        ),
      );
      await tap(blocks.first);
      final active = find.descendant(
        of: full,
        matching: find.byType(TextField),
      );
      expect(
        tester.widget<TextField>(active).controller!.text,
        'Первый **абзац**.',
      );
      await tester.enterText(active, changed);
      await tap(find.byTooltip('Edit entire source'));
      final all = find.descendant(of: full, matching: find.byType(TextField));
      const merged = '$changed\r\n\r\nВторой <b>{{user}}</b>.';
      expect(tester.widget<TextField>(all).controller!.text, merged);
      await tester.enterText(all, '$merged\n');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tap(find.widgetWithText(FilledButton, 'Create'));
      expect(result?['description'], '$merged\n');
      expect(data['description'], raw);
      expect(tester.takeException(), isNull);
    },
  );
}
