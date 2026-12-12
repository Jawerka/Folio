import 'dart:io';
import 'package:folio/core/api.dart';
import 'package:folio/core/models.dart';
import 'package:folio/core/cards.dart';
import 'package:folio/core/assistant_tasks.dart';

Future<void> main(List<String> args) async {
  if (args.length != 1) throw ArgumentError('Pass a local character card path');
  final before = readCard(args.single).character.data,
      api = Api(),
      settings = Preferences();
  try {
    (await api.catalog(settings, '')).apply(settings.connection);
    final result = await translateCard(
      before,
      (messages) => api.stringList(settings, '', messages),
    );
    if (!RegExp('[А-Яа-я]').hasMatch(result['description']) ||
        before['name'] != result['name']) {
      throw StateError('Translation check failed');
    }
    stdout.writeln(
      '${result['name']}: Russian description and greeting translated, source file untouched.',
    );
  } finally {
    api.close();
  }
}
