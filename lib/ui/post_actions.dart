part of 'studio.dart';

extension _PostActions on _StudioState {
  Widget copyButton(String text) => IconButton(
    tooltip: t('Копировать текст', 'Copy text'),
    icon: Icon(Icons.copy_rounded, size: 15, color: context.muted),
    style: IconButton.styleFrom(
      minimumSize: const Size(30, 26),
      padding: EdgeInsets.zero,
    ),
    onPressed: () => guard(() => copyText(text)),
  );

  Future<void> copyText(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) notify(t('Текст скопирован', 'Text copied'));
  }

  void appendTurn(Project owner, Story scene, Turn turn) {
    scene.turns.add(turn);
    try {
      lib.saveStory(owner, scene);
    } catch (_) {
      scene.turns.removeLast();
      rethrow;
    }
  }

  void amend(Project owner, Story scene, Turn turn, String text) {
    if (selectedStory == scene) discardSuggestion();
    final index = scene.turns.indexOf(turn);
    if (index < 0) throw StateError('Message moved');
    final previous = turn.text, oldMemory = List.of(scene.memory);
    final alternate = turn.previousText, summary = scene.summary;
    if (summary != null && index > 0 && index < summary.end) {
      scene.summary = null;
    }
    turn.previousText = previous;
    turn.text = text;
    scene.memory.removeWhere((b) => b.end > index);
    try {
      lib.saveStory(owner, scene);
    } catch (_) {
      turn.previousText = alternate;
      turn.text = previous;
      scene.summary = summary;
      scene.memory
        ..clear()
        ..addAll(oldMemory);
      rethrow;
    }
    refresh();
    if (summary != null && scene.summary == null) {
      notify(
        t(
          'Сводка снята после правки. Контекст можно сжать снова.',
          'Summary cleared after the edit. You can compress this chat again.',
        ),
      );
    }
  }

  Widget postMenu(Turn turn) => PopupMenuButton<String>(
    tooltip: t('Действия с постом', 'Post actions'),
    icon: Icon(Icons.more_horiz, size: 16, color: context.muted),
    padding: EdgeInsets.zero,
    constraints: const BoxConstraints(minWidth: 158),
    style: IconButton.styleFrom(
      minimumSize: const Size(28, 24),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
    itemBuilder: (c) => [
      if (!turn.imageOnly)
        PopupMenuItem(
          value: 'edit',
          enabled: !busy,
          child: Text(t('Изменить пост', 'Edit post')),
        ),
      if (turn.previousText != null)
        PopupMenuItem(
          value: 'previous',
          enabled: !busy,
          child: Text(t('Вернуть предыдущий текст', 'Restore previous text')),
        ),
      if (turn.role == 'assistant' && !turn.imageOnly)
        PopupMenuItem(
          value: 'redo',
          enabled: !busy,
          child: Text(t('Перегенерировать ответ', 'Regenerate reply')),
        ),
      PopupMenuItem(
        value: 'draw',
        enabled: !busy,
        child: Text(t('Иллюстрировать этот пост', 'Illustrate this post')),
      ),
      if (turn.text.isNotEmpty)
        PopupMenuItem(
          value: 'copy',
          child: Text(t('Копировать текст', 'Copy text')),
        ),
    ],
    onSelected: (action) => guard(() async {
      if (action == 'copy') {
        await copyText(turn.text);
        return;
      }
      if (busy) return;
      if (action == 'previous' && turn.previousText != null) {
        amend(project, story, turn, turn.previousText!);
        return;
      }
      if (action == 'redo') {
        await send(regenerate: turn);
        return;
      }
      if (action == 'draw') {
        await generate(at: turn);
        return;
      }
      final edited = await askText(
        context,
        t('Изменить пост', 'Edit post'),
        t('Текст', 'Text'),
        initial: turn.text,
        lines: 4,
      );
      if (edited != null && edited != turn.text) {
        amend(project, story, turn, edited);
      }
    }),
  );

  Future<void> deletePicture(
    Project owner,
    Story scene,
    Turn turn,
    Attachment file,
  ) async {
    if (busy) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => Sheet(
        t('Удалить иллюстрацию?', 'Delete illustration?'),
        Text(
          t(
            'Иллюстрация исчезнет из этого поста. Копии, вложенные в другие посты, сохранятся.',
            'The illustration will be removed from this post. Other posts that use it keep their copy.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: Text(t('Отмена', 'Cancel')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(c).colorScheme.error,
              foregroundColor: Theme.of(c).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(c, true),
            child: Text(t('Удалить', 'Delete')),
          ),
        ],
      ),
    );
    if (yes != true) return;
    final fileIndex = turn.files.indexOf(file),
        index = scene.turns.indexOf(turn);
    if (fileIndex < 0 || index < 0) return;
    final oldMemory = List.of(scene.memory), summary = scene.summary;
    turn.files.removeAt(fileIndex);
    final empty = turn.imageOnly && turn.files.isEmpty;
    if (summary != null && index < summary.end && (empty || index > 0)) {
      scene.summary = null;
    }
    if (empty) {
      scene.turns.removeAt(index);
      scene.memory.removeWhere((b) => b.end > index);
    }
    try {
      lib.saveStory(owner, scene);
    } catch (_) {
      if (empty) scene.turns.insert(index, turn);
      scene.summary = summary;
      turn.files.insert(fileIndex, file);
      scene.memory
        ..clear()
        ..addAll(oldMemory);
      rethrow;
    }
    refresh();
    await cleanMedia(owner, file);
  }

  Future<void> cleanMedia(Project owner, Attachment file) async {
    final referenced =
        owner.stories.any(
          (s) => s.turns.any((t) => t.files.any((f) => f.file == file.file)),
        ) ||
        pending.entries.any(
          (e) =>
              e.key.startsWith('${owner.id}/') &&
              e.value.any((f) => f.file == file.file),
        );
    if (!referenced) {
      final disk = lib.media(owner, file);
      if (await disk.exists()) await disk.delete();
    }
  }
}
