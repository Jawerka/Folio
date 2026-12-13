import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio/core/chat_import.dart';

void main() {
  late Directory dir;
  late File file;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('folio-jsonl-');
    file = File('${dir.path}/chat.jsonl');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test(
    'Import order, names, active swipes and dates, skipping private metadata',
    () async {
      file.writeAsStringSync(
        '\uFEFF${[
          {
            'chat_metadata': {'private': 'private'},
          },
          {'name': 'Лия', 'is_user': true, 'mes': ' Первая\nстрока. ', 'send_date': '2024-7-21 @14h 05m 09s 123ms'},
          {'is_system': true, 'mes': 'hidden'},
          {
            'name': 'Нора',
            'is_user': false,
            'swipe_id': 1,
            'swipes': ['нет', 'да'],
            'extra': {'image': '/img'},
            'send_date': '2025-03-05T05:10:00Z',
          },
          {
            'name': 'Рой',
            'is_user': false,
            'mes': 'chosen',
            'swipes': ['old'],
          },
        ].map(jsonEncode).join('\r\n\r\n')}',
      );
      final chat = await readSillyTavernChat(file.path);
      expect(chat.turns.map((t) => t.text), [
        ' Первая\nстрока. ',
        'да',
        'chosen',
      ]);
      expect(chat.turns.map((t) => t.author), ['Лия', 'Нора', 'Рой']);
      expect(
        chat.turns.first.time.toUtc(),
        DateTime.utc(2024, 7, 21, 14, 5, 9, 123),
      );
      expect(chat.turns[1].time.toUtc(), DateTime.utc(2025, 3, 5, 5, 10));
      expect(chat.player, 'Лия');
      expect(chat.hidden, 1);
      expect(chat.hasMedia, isTrue);
    },
  );

  test(
    'Accept headerless chats and report a bad line without a partial result',
    () async {
      const message = '{"is_user":false,"name":"Друг","mes":"Привет"}';
      file.writeAsStringSync(message);
      expect(
        (await readSillyTavernChat(file.path)).turns.single.text,
        'Привет',
      );
      for (final (raw, date) in [
        ('June 19, 2023 2:20pm', DateTime(2023, 6, 19, 14, 20)),
        ('1700000000000', DateTime.fromMillisecondsSinceEpoch(1700000000000)),
      ]) {
        file.writeAsStringSync(
          jsonEncode({'is_user': true, 'mes': 'x', 'send_date': raw}),
        );
        expect((await readSillyTavernChat(file.path)).turns.single.time, date);
      }
      for (final (raw, line) in [
        ('$message\n\n{bad', 3),
        ('{}', 1),
        ('{"chat_metadata":{}}', 0),
      ]) {
        file.writeAsStringSync(raw);
        await expectLater(
          readSillyTavernChat(file.path),
          throwsA(isA<ChatImportError>().having((e) => e.line, 'line', line)),
        );
      }
    },
  );
}
