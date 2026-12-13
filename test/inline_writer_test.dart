import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio/ui/inline_writer.dart';

void main() {
  test(
    'Keyboard rewrite targets the draft at a collapsed caret and writes into an empty field',
    () async {
      final controller = TextEditingController(text: 'Короткий ход.');
      final writer = InlineWriter(
        controller,
        () {},
        (_, _, _) async => ['Короткий ход.', 'Новый ход.'],
      );
      addTearDown(() {
        writer.dispose();
        controller.dispose();
      });
      controller.selection = const TextSelection.collapsed(offset: 3);
      writer.openFromKeyboard();
      expect(writer.rewrite, isTrue);
      await writer.generate();
      expect(controller.text, 'Новый ход.');
      expect(writer.moves.count, 1);
      writer.cancel();
      expect(controller.text, 'Короткий ход.');
      expect(controller.selection.extentOffset, 3);
      controller.clear();
      writer.openFromKeyboard();
      expect(writer.rewrite, isFalse);
      expect(writer.canSubmit, isFalse);
    },
  );
  test(
    'Variants replace only the captured range and Esc restores the original selection',
    () async {
      final controller = TextEditingController.fromValue(
        const TextEditingValue(
          text: 'До слова после.',
          selection: TextSelection(baseOffset: 8, extentOffset: 3),
        ),
      );
      final initial = controller.value;
      final calls = <String>[];
      final writer = InlineWriter(controller, () {}, (_, task, _) async {
        calls.add(task);
        return calls.length == 1 ? ['ветра', 'дождя'] : ['рассвета'];
      });
      addTearDown(() {
        writer.dispose();
        controller.dispose();
      });
      writer.open();
      writer.instruction.text = 'Выразительнее';
      await writer.generate();
      expect(controller.text, 'До ветра после.');
      expect(writer.panelOpen, isFalse);
      writer.moves.move(1);
      expect(controller.text, 'До дождя после.');
      writer.open();
      writer.instruction.text = 'Короче';
      await writer.generate();
      expect(calls.last, contains('Выразительнее'));
      expect(calls.last, contains('Короче'));
      expect(calls.last, contains('"revise_this_version":"дождя"'));
      writer.cancel();
      expect(controller.value, initial);
    },
  );
  test(
    'A delayed result cannot overwrite a hand edit or reappear after cancellation',
    () async {
      final controller = TextEditingController(text: 'Мой ход');
      var pending = Completer<List<String>>();
      final writer = InlineWriter(
        controller,
        () {},
        (_, _, _) => pending.future,
      );
      addTearDown(() {
        writer.dispose();
        controller.dispose();
      });
      writer.open();
      writer.instruction.text = 'Продолжи';
      final first = writer.generate();
      controller.text = 'Пишу сам';
      pending.complete(['поздний ответ']);
      await first;
      expect(controller.text, 'Пишу сам');
      expect(writer.active, isFalse);
      pending = Completer<List<String>>();
      writer.open();
      writer.instruction.text = 'Новая попытка';
      final second = writer.generate();
      writer.cancel();
      pending.complete(['лишний ход']);
      await second;
      expect(controller.text, 'Пишу сам');
      expect(writer.moves.visible, isFalse);
    },
  );
}
