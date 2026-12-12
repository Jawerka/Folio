part of 'store.dart';

RandomAccessFile _lockDirectory(Directory d) {
  final lock = File(
    p.join(d.path, '.folio.lock'),
  ).openSync(mode: FileMode.append);
  try {
    lock.lockSync(FileLock.exclusive);
    return lock;
  } catch (_) {
    lock.closeSync();
    rethrow;
  }
}

Future<void> _copyTree(Directory src, Directory dst) async {
  await dst.create();
  await for (final child in src.list(followLinks: false)) {
    final name = p.join(dst.path, p.basename(child.path));
    if (child is Directory) {
      await _copyTree(child, Directory(name));
    } else if (child is File) {
      await child.copy(name);
    } else {
      throw FileSystemException(
        'Папка содержит ссылку. Перенос остановлен',
        child.path,
      );
    }
  }
}

Future<bool> _sameTree(Directory a, Directory b) async {
  if (!await b.exists()) return false;
  final left = await a.list(followLinks: false).toList(),
      right = await b.list(followLinks: false).toList();
  if (left.length != right.length) return false;
  for (final src in left) {
    final dst = p.join(b.path, p.basename(src.path)),
        kind = await FileSystemEntity.type(dst, followLinks: false);
    if (src is Directory && kind == FileSystemEntityType.directory) {
      if (!await _sameTree(src, Directory(dst))) return false;
    } else if (src is File && kind == FileSystemEntityType.file) {
      final file = File(dst);
      if (await src.length() != await file.length()) return false;
      final r = await src.open();
      try {
        await for (final bytes in file.openRead()) {
          final chunk = await r.read(bytes.length);
          if (chunk.length != bytes.length) return false;
          for (var i = 0; i < bytes.length; i++) {
            if (bytes[i] != chunk[i]) return false;
          }
        }
        if (await r.position() != await r.length()) return false;
      } finally {
        await r.close();
      }
    } else {
      return false;
    }
  }
  return true;
}

extension ProjectStorage on Library {
  Future<(List<Project>, List<String>)> relocate(
    Directory selected, {
    required bool move,
  }) async {
    final old = Directory(await projectsDir.resolveSymbolicLinks());
    final next = Directory(await selected.resolveSymbolicLinks());
    if (p.equals(old.path, next.path)) return (load(), <String>[]);
    if (p.isWithin(old.path, next.path) || p.isWithin(next.path, old.path)) {
      throw const FormatException(
        'Папки библиотек не могут быть вложены друг в друга.',
      );
    }
    final lock = _lockDirectory(next);
    Directory? staging;
    final originals = <Directory>[], retained = <String>[];
    var committed = false;
    try {
      _loadFrom(next);
      if (move) {
        staging = await next.createTemp('.folio-transfer-');
        for (final pr in load()) {
          final src = dir(pr), dst = Directory(_checked(next, pr.id));
          originals.add(src);
          if (await dst.exists()) {
            if (!await _sameTree(src, dst)) {
              throw FileSystemException(
                'В новой папке другая версия приключения',
                dst.path,
              );
            }
          } else {
            final copy = Directory(p.join(staging.path, pr.id));
            await _copyTree(src, copy);
            if (!await _sameTree(src, copy)) {
              throw FileSystemException(
                'Содержимое изменилось во время копирования',
                src.path,
              );
            }
          }
        }
        // Only publish fully verified copies. Identical copies are safe on retry after an interruption.
        for (final copy in staging.listSync().whereType<Directory>()) {
          final dst = _checked(next, p.basename(copy.path));
          if (await Directory(dst).exists()) {
            throw FileSystemException('Конфликт имён', dst);
          }
          await copy.rename(dst);
        }
      }
      final projects = _loadFrom(next);
      if (move && projects.isEmpty && _noDemo(old).existsSync()) {
        _noDemo(next).createSync();
      }
      _write(_locationFile, {'path': next.path});
      final oldLock = _storageLock;
      _location = next;
      _storageLock = lock;
      committed = true;
      try {
        for (final src in originals) {
          try {
            final other = Directory(p.join(next.path, p.basename(src.path)));
            if (await _sameTree(src, other)) {
              await src.delete(recursive: true);
            } else {
              retained.add(src.path);
            }
          } catch (_) {
            retained.add(src.path);
          }
        }
      } finally {
        oldLock?.closeSync();
      }
      return (projects, retained);
    } finally {
      if (!committed) lock.closeSync();
      if (staging != null && await staging.exists()) {
        await staging.delete(recursive: true);
      }
    }
  }
}
