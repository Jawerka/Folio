import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio/core/assistant_tasks.dart';

void main() {
  test(
    'English text and Forge identifiers bypass the language model',
    () async {
      const input =
          'moonlight, <lora:Ночная_сцена:0.8> __стиль_сцены__ embedding:звезда';
      expect(
        await translateImagePrompt(
          input,
          (_) => fail('Unexpected model request'),
        ),
        input,
      );
    },
  );

  test(
    'Mixed-language prompt preserves control syntax and English tags',
    () async {
      const input =
          'RAW photo, (лунный лес:1.25) BREAK\n[лиса|волк], <lora:Зима:0.8>';
      final actual = await translateImagePrompt(input, (messages) async {
        expect(jsonDecode(messages.last['content'] as String), [
          'лунный лес',
          'лиса',
          'волк',
        ]);
        return '{"items":["moonlit forest","fox","wolf"]}';
      });
      expect(
        actual,
        'RAW photo, (moonlit forest:1.25) BREAK\n[fox|wolf], <lora:Зима:0.8>',
      );
    },
  );

  test(
    'Rejects an incomplete or untranslated response before rendering',
    () async {
      for (final reply in [
        '{}',
        '{"items":[]}',
        '{"items":["луна"]}',
        '{"items":["moon луна"]}',
        '{"items":[" "]}',
      ]) {
        await expectLater(
          translateImagePrompt('луна', (_) async => reply),
          throwsFormatException,
        );
      }
    },
  );
}
