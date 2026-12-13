part of 'studio.dart';

extension _LibraryViews on _StudioState {
  Widget emptyLibrary() => Scaffold(
    appBar: AppBar(
      title: const Text('Folio'),
      actions: [
        ToolIcon(
          Icons.tune_rounded,
          t('Настройки', 'Settings'),
          busy ? null : () => guard(settings),
        ),
      ],
    ),
    body: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Mark(),
          const SizedBox(height: 16),
          Text(
            t('Приключений пока нет', 'No adventures yet'),
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              OutlinedButton.icon(
                onPressed: busy ? null : () => guard(importProject),
                icon: const Icon(Icons.file_upload_outlined),
                label: Text(t('Импорт карточки', 'Import card')),
              ),
              FilledButton.icon(
                onPressed: busy ? null : () => guard(() => editProject(null)),
                icon: const Icon(Icons.add),
                label: Text(t('Создать приключение', 'New adventure')),
              ),
            ],
          ),
        ],
      ),
    ),
  );

  Future<bool> removeAdventure(Project target) async {
    if (busy || !widget.projects.contains(target)) return false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (c) => Sheet(
        t(
          'Удалить приключение «${target.title}»?',
          'Delete adventure “${target.title}”?',
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              t(
                'Все чаты и вся информация этого приключения будут удалены безвозвратно.',
                'All chats and all data in this adventure will be permanently deleted.',
              ),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 10),
            Text(
              t(
                'Персонаж — ${target.character.name}. Чатов — ${target.stories.length}.',
                'Character · ${target.character.name}. Chats · ${target.stories.length}.',
              ),
            ),
            const SizedBox(height: 8),
            Text(
              t(
                'Будет удалена вся папка, включая память, документы мира, иллюстрации и вложения.',
                'The entire folder, including memories, world documents, illustrations and attachments, will be deleted.',
              ),
            ),
            const SizedBox(height: 8),
            SelectableText(
              lib.dir(target).path,
              style: TextStyle(color: c.muted, fontSize: 12),
            ),
          ],
        ),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(c, false),
            child: Text(t('Отмена', 'Cancel')),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(c).colorScheme.error,
              foregroundColor: Theme.of(c).colorScheme.onError,
            ),
            icon: const Icon(Icons.delete_forever_outlined),
            label: Text(t('Удалить приключение', 'Delete adventure')),
            onPressed: () => Navigator.pop(c, true),
          ),
        ],
      ),
    );
    if (!mounted ||
        confirmed != true ||
        busy ||
        !widget.projects.contains(target)) {
      return false;
    }
    final stage = lib.stageProjectDeletion(target);
    refresh(() => removingProject = true);
    try {
      final projects = widget.projects, index = projects.indexOf(target);
      projects.removeAt(index);
      final prefix = '${target.id}/';
      drafts.removeWhere((key, _) => key.startsWith(prefix));
      pending.removeWhere((key, _) => key.startsWith(prefix));
      if (target == selectedProject) {
        clearSelection();
        if (projects.isNotEmpty) {
          final next = index < projects.length
              ? projects[index]
              : projects.last;
          choose(
            next,
            next.stories.firstOrNull ??
                lib.newStory(
                  next,
                  t('Новая история', 'New story'),
                  prefs.player,
                ),
          );
        } else {
          lib.savePrefs(prefs);
        }
      }
    } finally {
      unawaited(finishRemoval(stage));
    }
    return true;
  }

  Future<void> finishRemoval(Directory stage) async {
    try {
      await lib.finishProjectDeletion(stage);
    } on FileSystemException catch (e) {
      if (mounted) {
        notify(
          t(
            'Часть файлов ещё на диске. Folio повторит удаление при открытии библиотеки. $e',
            'Some files are still on disk. Folio will retry deletion when the library opens. $e',
          ),
        );
      }
    } finally {
      refresh(() => removingProject = false);
    }
  }

  Widget storyRow(Story target) {
    final armed = armedForDeletion == target;
    final colors = Theme.of(context).colorScheme;
    return Row(
      key: ObjectKey(target),
      children: [
        Expanded(
          child: Tooltip(
            message: target.title,
            excludeFromSemantics: true,
            child: NavItem(Icons.chat_bubble_outline_rounded, target.title, () {
              if (section != Section.chat || target != selectedStory) {
                choose(project, target);
              }
              scaffold.currentState?.closeDrawer();
            }, selected: section == Section.chat && target == story),
          ),
        ),
        TapRegion(
          onTapOutside: armed ? (_) => armChatDeletion(null) : null,
          child: IconButton(
            tooltip: armed
                ? t(
                    'Подтвердить удаление «${target.title}»',
                    'Confirm deletion of “${target.title}”',
                  )
                : t(
                    'Удалить чат «${target.title}»',
                    'Delete chat “${target.title}”',
                  ),
            icon: Icon(armed ? Icons.delete_forever : Icons.delete_outline),
            style: IconButton.styleFrom(
              iconSize: 17,
              foregroundColor: armed ? colors.onError : context.muted,
              backgroundColor: armed ? colors.error : null,
            ),
            onPressed: busy
                ? null
                : () => guard(() => requestStoryDeletion(target)),
          ),
        ),
      ],
    );
  }

  void requestStoryDeletion(Story target) {
    if (busy || !project.stories.contains(target)) return;
    if (armedForDeletion != target) {
      armChatDeletion(target);
      return;
    }
    armChatDeletion(null);
    final id = storyKey(project, target);
    final neighbor = lib.deleteStory(
      project,
      target,
      t('Новая история', 'New story'),
      prefs.player,
    );
    pending.remove(id);
    if (story == target) {
      choose(project, neighbor);
    } else {
      refresh();
    }
    drafts.remove(id);
  }

  Future<void> importChat() async {
    final owner = project;
    final file = await openFile(
      acceptedTypeGroups: [
        const XTypeGroup(label: 'SillyTavern JSONL', extensions: ['jsonl']),
      ],
    );
    if (file == null || !mounted || selectedProject != owner) return;
    final path = file.path;
    late final ImportedChat chat;
    try {
      chat = await Isolate.run(() => readSillyTavernChat(path));
    } on ChatImportError catch (e) {
      if (mounted) {
        notify(
          e.line == 0
              ? t(
                  'В файле нет игровых сообщений',
                  'The file contains no story messages',
                )
              : t(
                  'Ошибка формата в строке ${e.line}',
                  'Invalid chat format on line ${e.line}',
                ),
        );
      }
      return;
    }
    if (!mounted || selectedProject != owner) return;
    await addStory(
      imported: chat,
      title: p.basenameWithoutExtension(file.name),
    );
  }

  Future<void> addStory({ImportedChat? imported, String title = ''}) async {
    final owner = project;
    final book = lib.personas;
    var player =
        book.profiles
            .where(
              (p) =>
                  !p.archived &&
                  p.name.toLowerCase() == imported?.player.toLowerCase(),
            )
            .firstOrNull ??
        book.defaultProfile;
    final name = await askText(
      context,
      imported == null
          ? t('Новая история', 'New story')
          : t('Импорт чата SillyTavern', 'Import SillyTavern chat'),
      t('Название истории', 'Story title'),
      initial: title,
      submitLabel: imported == null ? null : t('Импортировать', 'Import'),
      belowField: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (imported != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Text(
                [
                  t(
                    'Приключение «${owner.title}» · сообщений: ${imported.turns.length}',
                    '${owner.title} · ${imported.turns.length} messages',
                  ),
                  t(
                    'Переносятся выбранные варианты реплик.',
                    'The selected version of each message is imported.',
                  ),
                  if (imported.hidden > 0)
                    t(
                      'Скрытые сообщения пропущены: ${imported.hidden}.',
                      'Hidden messages skipped: ${imported.hidden}.',
                    ),
                  if (imported.hasMedia)
                    t(
                      'Медиафайлы нужно прикрепить отдельно.',
                      'Attach the media files separately.',
                    ),
                ].join('\n'),
              ),
            ),
          DropdownButtonFormField<PlayerPersona>(
            initialValue: player,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: t('Герой игрока', 'Player character'),
            ),
            items: [
              for (final p in book.profiles.where((p) => !p.archived))
                DropdownMenuItem(
                  value: p,
                  child: Text(p.name, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (p) {
              if (p != null) player = p;
            },
          ),
        ],
      ),
    );
    if (name != null && mounted && selectedProject == owner) {
      choose(
        owner,
        lib.newStory(
          owner,
          name,
          prefs.player,
          asPlayer: player,
          importedTurns: imported?.turns,
        ),
      );
      scaffold.currentState?.closeDrawer();
    }
  }

  Future<void> renameStory() async {
    final title = await askText(
      context,
      t('Название истории', 'Story title'),
      t('Название', 'Title'),
      initial: story.title,
    );
    if (title != null) {
      story.title = title;
      lib.saveStory(project, story);
      refresh();
    }
  }

  Future<void> projectPicker() async {
    final id = await showDialog<String>(
      context: context,
      builder: (c) => Sheet(
        t('Мои приключения', 'My adventures'),
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final pr in widget.projects)
              ListTile(
                leading: Icon(Icons.auto_stories_outlined, color: c.accent),
                title: Text(pr.title),
                subtitle: Text(pr.character.name),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (pr == selectedProject)
                      Icon(Icons.check, color: c.accent),
                    ToolIcon(
                      Icons.delete_outline,
                      t(
                        'Удалить приключение «${pr.title}»',
                        'Delete adventure “${pr.title}”',
                      ),
                      busy
                          ? null
                          : () => guard(() async {
                              if (await removeAdventure(pr) && c.mounted) {
                                Navigator.pop(c);
                              }
                            }),
                    ),
                  ],
                ),
                onTap: () => Navigator.pop(c, pr.id),
              ),
          ],
        ),
        actions: [
          TextButton.icon(
            onPressed: () => Navigator.pop(c, 'import'),
            icon: const Icon(Icons.file_upload_outlined),
            label: Text(t('Импорт карточки', 'Import card')),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(c, 'create'),
            icon: const Icon(Icons.add),
            label: Text(t('Создать приключение', 'New adventure')),
          ),
        ],
      ),
    );
    if (id == null) return;
    scaffold.currentState?.closeDrawer();
    if (id == 'import') {
      await importProject();
      return;
    }
    if (id == 'create') {
      await editProject(null);
      return;
    }
    final next = widget.projects.firstWhere((v) => v.id == id);
    choose(next, next.stories.first);
  }

  Future<void> importProject() async {
    final file = await openFile(
      acceptedTypeGroups: [
        XTypeGroup(
          label: t('Карточки персонажей', 'Character cards'),
          extensions: const ['png', 'json', 'zip'],
        ),
      ],
    );
    if (file == null) return;
    final path = file.path;
    String? entry;
    if (p.extension(path).toLowerCase() == '.zip') {
      final names = await Isolate.run(() => cardNames(path));
      if (names.isEmpty) {
        throw FormatException(
          t(
            'В архиве нет карточек PNG или JSON',
            'No PNG or JSON cards in this archive',
          ),
        );
      }
      if (!mounted) return;
      entry = await showDialog<String>(
        context: context,
        builder: (c) => _ArchiveList(names),
      );
      if (entry == null) return;
    }
    final selected = entry;
    final data = await Isolate.run(() => readCard(path, selected));
    if (!mounted) return;
    await editProject(data);
  }

  Future<void> characterEditor() => editProject(null, editing: true);
  Future<void> editProject(CardImport? card, {bool editing = false}) async {
    final owner = selectedProject;
    final origin = editing
        ? project.character.data
        : card?.character.data ?? {};
    final config = Preferences.from(prefs.toJson());
    final result = await showDialog<(String, Json)>(
      context: context,
      builder: (_) => CardEditor(
        editing: editing,
        title: editing ? owner!.title : str(origin['name']),
        data: Json.from(origin),
        ask: (m) => ask(config, m),
        onDelete: editing && owner != null && !busy
            ? () => removeAdventure(owner)
            : null,
      ),
    );
    if (result == null) return;
    final (title, data) = result;
    if (editing) {
      final old = project.character, updated = Character(data);
      final oldEntries = rows(old.data['character_book']?['entries']),
          newEntries = rows(data['character_book']?['entries']);
      for (var i = 0; i < oldEntries.length && i < newEntries.length; i++) {
        final before = Lore.from(oldEntries[i]),
            after = Lore.from(newEntries[i]);
        for (final rule in project.lore.where(
          (r) =>
              r.content == before.content &&
              r.keys.join('\n') == before.keys.join('\n'),
        )) {
          rule.content = after.content;
          rule.keys = after.keys;
        }
      }
      project.title = title;
      project.character = updated;
      lib.saveProject(project);
      for (final scene in project.stories) {
        final first = scene.turns.firstOrNull;
        if (scene.turns.length == 1 &&
            first?.role == 'assistant' &&
            first!.text ==
                old.expand(old.greeting, lib.playerFor(scene).name) &&
            old.greeting != updated.greeting) {
          amend(
            project,
            scene,
            first,
            updated.expand(updated.greeting, lib.playerFor(scene).name),
          );
        }
      }
      refresh();
      return;
    }
    final pr = lib.create(
      title,
      Character(data),
      t('Первая встреча', 'First encounter'),
      prefs.player,
      avatar: card?.avatar,
    );
    widget.projects.add(pr);
    choose(pr, pr.stories.first);
  }

  Widget pageHeading(
    String title,
    IconData icon,
    VoidCallback? action,
    String hint,
  ) {
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              fontFamily: 'Spectral',
              fontSize: 29,
              height: 1.16,
              fontWeight: FontWeight.w600,
              color: context.ink,
            ),
          ),
        ),
        if (action != null) ToolIcon(icon, hint, action, color: context.accent),
      ],
    );
  }

  Widget panelBox(Widget child) => Material(
    color: context.raised,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(13),
      side: BorderSide(color: context.line),
    ),
    clipBehavior: Clip.antiAlias,
    child: child,
  );
  Future<void> editDoc(File file, {bool fresh = false}) async {
    final original = fresh ? '' : file.readAsStringSync();
    final text = await askText(
      context,
      p.basename(file.path),
      t('Текст документа', 'Document text'),
      initial: original,
      lines: 7,
      allowEmpty: true,
    );
    if (text == null) return;
    if (!fresh &&
        !lib.documents(project).any((f) => p.equals(f.path, file.path))) {
      throw StateError(t('Документ был перемещён', 'Document moved'));
    }
    if (file.existsSync() && (fresh || file.readAsStringSync() != original)) {
      throw StateError(
        t(
          'Файл изменился на диске. Откройте его снова.',
          'File changed on disk. Reopen it.',
        ),
      );
    }
    final tmp = File('${file.path}.${newId()}.tmp');
    try {
      tmp.writeAsStringSync(text, flush: true);
      tmp.renameSync(file.path);
    } finally {
      if (tmp.existsSync()) tmp.deleteSync();
    }
    refresh();
  }

  Future<void> addDoc() async {
    File document(String name) => File(
      p.join(
        lib.dir(project).path,
        ['.txt', '.md'].contains(p.extension(name).toLowerCase())
            ? name
            : '$name.md',
      ),
    );
    final name = await askText(
      context,
      t('Новый документ', 'New document'),
      t('Имя файла', 'Filename'),
      validate: (value) {
        if (RegExp(r'[\\/:*?"<>|\x00-\x1f]').hasMatch(value) ||
            RegExp(
              r'^(con|prn|aux|nul|com[1-9¹²³]|lpt[1-9¹²³])(\.|$)',
              caseSensitive: false,
            ).hasMatch(value) ||
            value.startsWith('.') ||
            value.endsWith('.')) {
          return t('Недопустимое имя файла', 'Invalid filename');
        }
        if (FileSystemEntity.typeSync(
              document(value).path,
              followLinks: false,
            ) !=
            FileSystemEntityType.notFound) {
          return t('Файл уже существует', 'File already exists');
        }
        return null;
      },
    );
    if (name == null) return;
    await editDoc(document(name), fresh: true);
  }

  Widget worldView() {
    final docs = lib.documents(project);
    documentCount = docs.length;
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        pageHeading(
          sectionName(Section.world),
          Icons.note_add_outlined,
          () => guard(addDoc),
          t('Новый документ', 'New document'),
        ),
        const SizedBox(height: 8),
        Text(
          t(
            'Файлы .md и .txt из папки приключения читаются перед каждым ответом. Сюда можно положить описание мира, других персонажей и себя.',
            'Each reply uses the .md and .txt files in the adventure folder. Add notes about the world, other characters or yourself.',
          ),
          style: TextStyle(color: context.muted, height: 1.5),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            TextButton.icon(
              icon: const Icon(Icons.refresh, size: 16),
              onPressed: () => refresh(),
              label: Text(t('Обновить', 'Refresh')),
            ),
          ],
        ),
        const SizedBox(height: 8),
        for (final file in docs)
          Padding(
            padding: const EdgeInsets.only(bottom: 9),
            child: panelBox(
              ListTile(
                leading: Icon(
                  Icons.description_outlined,
                  color: context.accent,
                ),
                title: Text(p.relative(file.path, from: lib.dir(project).path)),
                subtitle: Text(
                  '${(file.lengthSync() / 1024).toStringAsFixed(1)} KB',
                ),
                trailing: const Icon(Icons.edit_outlined, size: 16),
                onTap: () => guard(() => editDoc(file)),
              ),
            ),
          ),
      ],
    );
  }

  Future<void> editLore([Lore? existing]) async {
    var keys = existing?.keys.join(', ') ?? '',
        content = existing?.content ?? '',
        constant = existing?.constant ?? false;
    final form = GlobalKey<FormState>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, update) => Sheet(
          existing == null
              ? t('Новый триггер', 'New trigger')
              : t('Изменить триггер', 'Edit trigger'),
          Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ExpandableFormField(
                  enabled: !constant,
                  initial: keys,
                  minLines: 1,
                  maxLines: 3,
                  label: t(
                    'Ключевые слова через запятую',
                    'Keywords, separated by commas',
                  ),
                  onChanged: (v) => keys = v,
                  validator: (v) =>
                      !constant &&
                          (v ?? '').split(',').every((s) => s.trim().isEmpty)
                      ? t('Введите слово', 'Enter a keyword')
                      : null,
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(t('Включать в каждый ответ', 'Always include')),
                  value: constant,
                  onChanged: (v) => update(() => constant = v),
                ),
                ExpandableFormField(
                  initial: content,
                  minLines: 4,
                  maxLines: 9,
                  label: t('Что добавить в контекст', 'What to add to context'),
                  onChanged: (v) => content = v,
                  validator: (v) => v == null || v.trim().isEmpty
                      ? t('Введите текст', 'Enter text')
                      : null,
                ),
              ],
            ),
          ),
          width: 1000,
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: Text(t('Отмена', 'Cancel')),
            ),
            FilledButton(
              onPressed: () {
                if (form.currentState!.validate()) Navigator.pop(c, true);
              },
              child: Text(t('Сохранить', 'Save')),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final rule = Lore(
      keys.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList(),
      content.trim(),
      constant: constant,
      enabled: existing?.enabled ?? true,
    );
    if (existing == null) {
      project.lore.add(rule);
    } else {
      project.lore[project.lore.indexOf(existing)] = rule;
    }
    lib.saveProject(project);
    refresh();
  }

  Future<void> removeLore(Lore rule) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => Sheet(
        t('Удалить триггер?', 'Delete trigger?'),
        Text(
          [
            rule.constant
                ? t('Всегда включён в контекст', 'Always included in context')
                : rule.keys.join(', '),
            rule.content,
          ].join('\n\n'),
          maxLines: 5,
          overflow: TextOverflow.ellipsis,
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
    if (ok == true) {
      project.lore.remove(rule);
      lib.saveProject(project);
      refresh();
    }
  }

  Widget loreView() {
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        pageHeading(
          sectionName(Section.lore),
          Icons.add,
          () => guard(editLore),
          t('Новый триггер', 'New trigger'),
        ),
        const SizedBox(height: 8),
        Text(
          t(
            'Слово или фраза в последних четырёх сообщениях добавляет запись в контекст. Регистр букв не важен.',
            'A keyword or phrase in the last four messages adds its entry to context. Matching is case-insensitive.',
          ),
          style: TextStyle(color: context.muted, height: 1.5),
        ),
        const SizedBox(height: 22),
        panelBox(
          Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 13,
                ),
                child: Row(
                  children: [
                    Expanded(flex: 2, child: Caption(t('Ключи', 'Keys'))),
                    Expanded(
                      flex: 3,
                      child: Caption(t('Содержание', 'Content')),
                    ),
                    const SizedBox(width: 76),
                  ],
                ),
              ),
              for (final rule in project.lore) ...[
                Divider(height: 1, color: context.line),
                Padding(
                  padding: const EdgeInsets.all(11),
                  child: Row(
                    children: [
                      Expanded(
                        flex: 2,
                        child: Text(
                          rule.constant
                              ? t('Всегда', 'Always')
                              : rule.keys.join(', '),
                          style: TextStyle(color: context.accent, fontSize: 13),
                        ),
                      ),
                      Expanded(
                        flex: 3,
                        child: InkWell(
                          onTap: () => guard(() => editLore(rule)),
                          child: Text(
                            rule.content,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                      ),
                      Checkbox(
                        semanticLabel: t(
                          'Активировать триггер',
                          'Enable trigger',
                        ),
                        value: rule.enabled,
                        onChanged: (v) => guard(() {
                          rule.enabled = v!;
                          lib.saveProject(project);
                          refresh();
                        }),
                      ),
                      PopupMenuButton<String>(
                        tooltip: t('Действия', 'Actions'),
                        icon: const Icon(Icons.more_vert, size: 17),
                        onSelected: (v) => guard(
                          () => v == 'edit' ? editLore(rule) : removeLore(rule),
                        ),
                        itemBuilder: (_) => [
                          PopupMenuItem(
                            value: 'edit',
                            child: Text(t('Изменить', 'Edit')),
                          ),
                          PopupMenuItem(
                            value: 'delete',
                            child: Text(t('Удалить', 'Delete')),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
              if (project.lore.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(
                    t(
                      'Добавьте первый триггер кнопкой +.',
                      'Use + to add your first trigger.',
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget galleryView() {
    final items = [
      for (final s in project.stories)
        for (final turn in s.turns)
          for (final a in turn.files) (s, a, turn),
    ];
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        pageHeading(
          sectionName(Section.gallery),
          Icons.image_outlined,
          null,
          '',
        ),
        const SizedBox(height: 14),
        if (items.isEmpty)
          panelBox(
            Padding(
              padding: const EdgeInsets.all(26),
              child: Text(
                t(
                  'Здесь появятся вложения и иллюстрации из историй приключения.',
                  'Attachments and illustrations from this adventure’s stories appear here.',
                ),
                style: TextStyle(color: context.muted),
              ),
            ),
          ),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            for (final pair in items)
              SizedBox(
                width: 172,
                child: panelBox(
                  InkWell(
                    onTap: () => guard(() => preview(project, pair.$2)),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ClipRRect(
                          borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(12),
                          ),
                          child: SizedBox(
                            height: 112,
                            child: pair.$2.video
                                ? const Icon(
                                    Icons.play_circle_outline,
                                    size: 36,
                                  )
                                : Image.file(
                                    lib.media(project, pair.$2),
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, _, _) =>
                                        const Icon(Icons.broken_image_outlined),
                                  ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.all(10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                pair.$2.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                pair.$1.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: context.muted,
                                ),
                              ),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  if (pair.$2.prompt.isNotEmpty)
                                    ToolIcon(
                                      Icons.refresh,
                                      t(
                                        'Перерисовать иллюстрацию',
                                        'Redraw illustration',
                                      ),
                                      busy
                                          ? null
                                          : () => guard(
                                              () => generate(
                                                scene: pair.$1,
                                                at: pair.$3,
                                                replaceFile: pair.$2,
                                              ),
                                            ),
                                    ),
                                  if (pair.$2.prompt.isNotEmpty)
                                    ToolIcon(
                                      Icons.delete_outline,
                                      t(
                                        'Удалить иллюстрацию',
                                        'Delete illustration',
                                      ),
                                      busy
                                          ? null
                                          : () => guard(
                                              () => deletePicture(
                                                project,
                                                pair.$1,
                                                pair.$3,
                                                pair.$2,
                                              ),
                                            ),
                                    ),
                                  ToolIcon(
                                    Icons.add_comment_outlined,
                                    t(
                                      'Вложить в текущую историю',
                                      'Attach to current story',
                                    ),
                                    () {
                                      if (!attachments.any(
                                        (a) => a.file == pair.$2.file,
                                      )) {
                                        attachments.add(pair.$2);
                                      }
                                      showSection(Section.chat);
                                      focus.requestFocus();
                                    },
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _ArchiveList extends StatefulWidget {
  const _ArchiveList(this.names);
  final List<String> names;
  @override
  State<_ArchiveList> createState() => _ArchiveListState();
}

class _ArchiveListState extends State<_ArchiveList> {
  String query = '';
  @override
  Widget build(BuildContext c) {
    final filtered = widget.names
        .where((s) => s.toLowerCase().contains(query.toLowerCase()))
        .toList();
    return AlertDialog(
      title: Text(c.t('Карточки в архиве', 'Cards in archive')),
      content: SizedBox(
        width: 500,
        height: 420,
        child: Column(
          children: [
            TextField(
              autofocus: true,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: c.t(
                  'Поиск по имени или папке',
                  'Search by name or folder',
                ),
              ),
              onChanged: (s) => setState(() => query = s),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: filtered.isEmpty
                  ? Center(
                      child: Text(
                        c.t('Карточки не найдены', 'No matching cards'),
                        style: TextStyle(color: c.muted),
                      ),
                    )
                  : ListView.builder(
                      itemCount: filtered.length,
                      itemBuilder: (_, i) => ListTile(
                        title: Text(
                          p.posix.basenameWithoutExtension(filtered[i]),
                        ),
                        subtitle: p.posix.dirname(filtered[i]) == '.'
                            ? null
                            : Text(p.posix.dirname(filtered[i])),
                        onTap: () => Navigator.pop(c, filtered[i]),
                      ),
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: Text(c.t('Отмена', 'Cancel')),
        ),
      ],
    );
  }
}
