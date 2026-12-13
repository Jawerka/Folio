import 'dart:convert';
import 'dart:io';

import 'models.dart';

class ImportedChat {
  final List<Turn> turns = [];
  String player = '';
  int hidden = 0;
  bool hasMedia = false;
}

class ChatImportError implements Exception {
  const ChatImportError(this.line);
  final int line;
}

// SillyTavern reads its legacy numeric "humanized" dates as UTC.
final _legacyDate = RegExp(
  r'^(\d{4})-(\d{1,2})-(\d{1,2})\s*@\s*(\d{1,2})h\s*(\d{1,2})m\s*(\d{1,2})s(?:\s*(\d{1,3})ms)?',
);

final _meridiemDate = RegExp(
  r'^(\w+)\s+(\d{1,2}),\s+(\d{4})\s+(\d{1,2}):(\d{1,2})\s*(am|pm)$',
  caseSensitive: false,
);

DateTime? _date(dynamic value) {
  final epoch = value is int
      ? value
      : value is String
      ? int.tryParse(value)
      : null;
  if (epoch != null && epoch >= 0 && epoch <= 8640000000000000) {
    return DateTime.fromMillisecondsSinceEpoch(epoch);
  }
  if (value is! String) return null;
  final iso = DateTime.tryParse(value);
  if (iso != null) return iso.toLocal();
  final match = _legacyDate.firstMatch(value);
  if (match != null) {
    int n(int i) => int.tryParse(match.group(i) ?? '') ?? 0;
    return DateTime.utc(n(1), n(2), n(3), n(4), n(5), n(6), n(7)).toLocal();
  }
  final older = _meridiemDate.firstMatch(value);
  if (older == null) return null;
  const months = [
    'jan',
    'feb',
    'mar',
    'apr',
    'may',
    'jun',
    'jul',
    'aug',
    'sep',
    'oct',
    'nov',
    'dec',
  ];
  final word = older[1]!.toLowerCase();
  final month = word.length < 3 ? 0 : months.indexOf(word.substring(0, 3)) + 1;
  if (month == 0) return null;
  final hour =
      int.parse(older[4]!) % 12 + (older[6]!.toLowerCase() == 'pm' ? 12 : 0);
  return DateTime(
    int.parse(older[3]!),
    month,
    int.parse(older[2]!),
    hour,
    int.parse(older[5]!),
  );
}

Future<ImportedChat> readSillyTavernChat(String path) async {
  final result = ImportedChat();
  var number = 0, first = true;
  DateTime? lastDate;
  try {
    final lines = File(
      path,
    ).openRead().transform(utf8.decoder).transform(const LineSplitter());
    await for (final line in lines) {
      number++;
      final raw = line.trim();
      if (raw.isEmpty) continue;
      final item = jsonDecode(raw);
      if (item is! Map) throw ChatImportError(number);
      final header =
          first &&
          !item.containsKey('mes') &&
          !item.containsKey('is_user') &&
          (item.containsKey('chat_metadata') ||
              item.containsKey('user_name') ||
              item.containsKey('character_name'));
      first = false;
      if (header) {
        lastDate = _date(item['create_date']);
        continue;
      }
      if (item['is_system'] == true) {
        result.hidden++;
        continue;
      }
      final user = item['is_user'];
      var message = item['mes'];
      final swipes = item['swipes'], id = item['swipe_id'] ?? 0;
      if (message == null &&
          swipes is List &&
          id is int &&
          id >= 0 &&
          id < swipes.length) {
        message = swipes[id];
      }
      if (user is! bool || message is! String) throw ChatImportError(number);
      final author = item['name'] is String
          ? (item['name'] as String).trim()
          : '';
      if (user && result.player.isEmpty) result.player = author;
      final extra = item['extra'];
      if (extra is Map &&
          [
            'image',
            'media',
            'file',
            'files',
            'video',
          ].any((k) => extra[k] != null)) {
        result.hasMedia = true;
      }
      lastDate = _date(item['send_date']) ?? lastDate ?? DateTime.now();
      result.turns.add(
        Turn(
          user ? 'user' : 'assistant',
          message,
          author: author.isEmpty ? null : author,
          time: lastDate,
        ),
      );
    }
  } on FormatException {
    throw ChatImportError(number > 0 ? number : 1);
  }
  if (result.turns.isEmpty) throw const ChatImportError(0);
  return result;
}
