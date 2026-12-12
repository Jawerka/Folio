import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;
import 'models.dart';

class CardImport {
  CardImport(this.character, this.avatar);
  final Character character;
  final Uint8List? avatar;
}

Iterable<String> _formats = ['.png', '.json'];
T _archive<T>(String path, T Function(Archive a) use) {
  final stream = InputFileStream(path);
  try {
    return use(ZipDecoder().decodeStream(stream));
  } finally {
    stream.closeSync();
  }
}

List<String> cardNames(String path) => _archive(
  path,
  (a) =>
      a.files
          .where(
            (f) =>
                f.isFile &&
                !f.isSymbolicLink &&
                _formats.contains(p.extension(f.name).toLowerCase()),
          )
          .map((f) => f.name)
          .toList()
        ..sort(),
);
CardImport readCard(String path, [String? entry]) {
  final bytes = entry == null
      ? File(path).readAsBytesSync()
      : _archive(path, (a) {
          final file = a.find(entry);
          if (file == null || file.size > 64 * 1024 * 1024) {
            throw const FormatException('Invalid card');
          }
          return file.readBytes()!;
        });
  Json? parsed;
  final png = p.extension(entry ?? path).toLowerCase() == '.png';
  if (png) {
    final view = ByteData.sublistView(bytes);
    if (bytes.length < 8 ||
        view.getUint32(0) != 0x89504e47 ||
        view.getUint32(4) != 0x0d0a1a0a) {
      throw const FormatException('Invalid PNG');
    }
    for (var i = 8; i + 12 <= bytes.length;) {
      final n = view.getUint32(i);
      if (i + 12 + n > bytes.length) {
        throw const FormatException('Incomplete PNG');
      }
      if (view.getUint32(i + 4) == 0x74455874) {
        final data = Uint8List.sublistView(bytes, i + 8, i + 8 + n);
        final zero = data.indexOf(0);
        if (zero >= 0) {
          final key = ascii.decode(data.sublist(0, zero), allowInvalid: true);
          if (key == 'chara' || key == 'ccv3') {
            final obj = jsonDecode(
              utf8.decode(
                base64.decode(ascii.decode(data.sublist(zero + 1)).trim()),
              ),
            );
            parsed = Json.from(obj as Map);
            if (key == 'ccv3') break;
          }
        }
      }
      i += 12 + n;
    }
  } else {
    parsed = Json.from(jsonDecode(utf8.decode(bytes)) as Map);
  }
  if (parsed == null) {
    throw const FormatException('PNG has no character card (chara / ccv3)');
  }
  final data = Character(Json.from((parsed['data'] ?? parsed) as Map));
  if (data.name.trim().isEmpty) {
    throw const FormatException('Missing character name');
  }
  return CardImport(data, png ? bytes : null);
}
