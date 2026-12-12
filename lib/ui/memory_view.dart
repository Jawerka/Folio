part of 'studio.dart';

extension _MemoryView on _StudioState {
  Future<void> changeFolder() async {
    if (busy) return;
    final path = await getDirectoryPath(
      initialDirectory: lib.projectsDir.path,
      confirmButtonText: t('Выбрать', 'Select'),
    );
    if (path == null || p.equals(path, lib.projectsDir.path) || !mounted) {
      return;
    }
    final move = await showDialog<bool>(
      context: context,
      builder: (c) => Sheet(
        t('Сменить папку приключений', 'Change adventures folder'),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText(path),
            const SizedBox(height: 12),
            Text(
              t(
                'Перенести текущие приключения в эту папку или открыть её как отдельную библиотеку?',
                'Move the current adventures here, or open this folder as a separate library?',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: Text(t('Отмена', 'Cancel')),
          ),
          OutlinedButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(t('Только открыть', 'Open only')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(t('Перенести приключения', 'Move adventures')),
          ),
        ],
      ),
    );
    if (move == null || !mounted) return;
    refresh(() => relocating = true);
    final navigator = Navigator.of(context, rootNavigator: true);
    final progress = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (c) => PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(
            children: [
              const CircularProgressIndicator(),
              const SizedBox(width: 16),
              Expanded(
                child: Text(t('Открываю библиотеку…', 'Opening library…')),
              ),
            ],
          ),
        ),
      ),
    );
    unawaited(navigator.push(progress));
    final oldProject = selectedProject?.id, oldStory = selectedStory?.id;
    try {
      final result = await lib.relocate(Directory(path), move: move);
      final projects = lib.withStarter(result.$1, prefs.player);
      if (!move) {
        drafts.clear();
        pending.clear();
        editor.clear();
      }
      widget.projects
        ..clear()
        ..addAll(projects);
      if (projects.isEmpty) {
        clearSelection();
        lib.savePrefs(prefs);
        return;
      }
      final next =
          projects.where((v) => v.id == oldProject).firstOrNull ??
          projects.first;
      choose(
        next,
        next.stories.where((v) => v.id == oldStory).firstOrNull ??
            next.stories.firstOrNull ??
            lib.newStory(
              next,
              t('Первая история', 'First story'),
              prefs.player,
            ),
      );
      notify(
        result.$2.isEmpty
            ? t('Папка приключений изменена', 'Adventures folder changed')
            : '${t('Сохранены изменившиеся исходные папки', 'Changed source folders retained')} · ${result.$2.join(', ')}',
      );
    } finally {
      if (progress.isActive) navigator.removeRoute(progress);
      refresh(() => relocating = false);
    }
  }

  Future<void> gather(
    Project owner,
    Story scene, {
    bool automatic = false,
  }) async {
    if (busy ||
        !widget.projects.contains(owner) ||
        !owner.stories.contains(scene) ||
        scene.covered >= scene.turns.length) {
      return;
    }
    final config = Preferences.from(prefs.toJson()), end = scene.turns.length;
    final api = Api();
    refresh(() => memoryBusy = true);
    try {
      final key = await prepareLlm(api, config);
      while (scene.covered < end) {
        final start = scene.covered;
        var stop = start + 1, units = turnEstimate(scene.turns[start]);
        while (stop < end &&
            stop - start < 16 &&
            units + turnEstimate(scene.turns[stop]) <
                config.contextLimit * .65) {
          units += turnEstimate(scene.turns[stop++]);
        }
        final batch = await extractBatch(
          scene,
          start,
          stop,
          (m) => api.stringList(config, key, m),
          config.language,
        );
        if (!mounted) return;
        scene.memory.add(batch);
        try {
          lib.saveStory(owner, scene);
        } catch (_) {
          scene.memory.removeLast();
          rethrow;
        }
        refresh();
      }
    } catch (e) {
      if (!automatic) rethrow;
      notify(
        '${t('Не удалось собрать факты', 'Could not collect facts')} · $e',
      );
    } finally {
      api.close();
      refresh(() => memoryBusy = false);
    }
  }

  Widget memoryView() {
    final c = context, plan = memoryPlan;
    return ListView(
      padding: const EdgeInsets.all(22),
      children: [
        pageHeading(
          t('Память приключения', 'Adventure memory'),
          Icons.blur_circular,
          null,
          '',
        ),
        const SizedBox(height: 14),
        panelBox(
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 17),
            child: MemoryMeter(key: ValueKey(draftKey), plan: plan),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '${t('Приблизительная оценка токенов. Резерв для ответа', 'Estimated token count. Reserved for the reply')} · ${plan.reserve}',
          style: TextStyle(color: c.muted, fontSize: 12),
        ),
        if (plan.omitted > 0)
          Text(
            '${t('Старых реплик за пределами запроса', 'Earlier turns outside this request')} · ${plan.omitted}',
            style: TextStyle(color: c.muted, fontSize: 12),
          ),
        if (!plan.fits)
          Text(
            story.summary != null
                ? t(
                    'Сводка, открывающая реплика и дальнейший диалог вместе с материалами приключения превышают окно модели.',
                    'The summary, opening message, later conversation and adventure materials exceed the model window.',
                  )
                : t(
                    'Постоянные материалы и последняя реплика превышают бюджет.',
                    'Pinned material and the last turn exceed the budget.',
                  ),
            style: TextStyle(color: Theme.of(c).colorScheme.error),
          ),
        const SizedBox(height: 16),
        Text(contextDescription(c, prefs.connection)),
        OutlinedButton.icon(
          onPressed: busy ? null : () => guard(() => settings(true)),
          icon: const Icon(Icons.tune, size: 16),
          label: Text(t('Настройки подключения', 'Connection settings')),
        ),
        const SizedBox(height: 22),
        Caption(t('Факты мира', 'World facts')),
        const SizedBox(height: 8),
        Text(
          t(
            'Folio извлекает факты из реплик и сохраняет их вместе с историей. Все чаты приключения получают эти факты.',
            'Folio extracts facts from messages and saves them with their source story. Every chat in the adventure can use them.',
          ),
          style: TextStyle(color: c.muted),
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<int>(
          key: ValueKey(project.id),
          initialValue: project.memoryEvery,
          decoration: InputDecoration(
            labelText: t(
              'Автосбор после ответа',
              'Automatic collection after a reply',
            ),
          ),
          items:
              ({
                    ...{0, 4, 8, 16, 32},
                    project.memoryEvery,
                  }.toList()..sort())
                  .map(
                    (n) => DropdownMenuItem(
                      value: n,
                      child: Text(
                        n == 0
                            ? t('Только вручную', 'Manual only')
                            : t(
                                'Каждые $n ${n == 4 || n == 32 ? 'сообщения' : 'сообщений'}',
                                'Every $n messages',
                              ),
                      ),
                    ),
                  )
                  .toList(),
          onChanged: busy
              ? null
              : (n) => guard(() {
                  project.memoryEvery = n!;
                  lib.saveProject(project);
                  refresh();
                }),
        ),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.tonalIcon(
            onPressed: busy || story.covered >= story.turns.length
                ? null
                : () => guard(() => gather(project, story)),
            icon: memoryBusy
                ? const SizedBox.square(
                    dimension: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.auto_awesome, size: 16),
            label: Text(
              memoryBusy
                  ? t('Извлекаю факты…', 'Collecting facts…')
                  : t('Собрать из этой истории', 'Collect from this story'),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          '${story.title} · ${story.covered} / ${story.turns.length}',
          style: TextStyle(color: c.muted, fontSize: 12),
        ),
        for (final scene in project.stories)
          for (final batch in scene.memory)
            for (final fact in batch.facts)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.bookmark_border, color: c.accent),
                title: Text(fact),
                subtitle: Text(
                  '${scene.title} · ${batch.start + 1}–${batch.end}',
                ),
                trailing: ToolIcon(
                  Icons.edit_outlined,
                  t('Исправить факт', 'Edit fact'),
                  busy
                      ? null
                      : () => guard(() async {
                          final value = await askText(
                            c,
                            t('Исправить факт', 'Edit fact'),
                            t(
                              'Очистите текст, чтобы убрать факт',
                              'Clear the text to remove this fact',
                            ),
                            initial: fact,
                            lines: 2,
                            allowEmpty: true,
                          );
                          if (value == null) return;
                          final i = batch.facts.indexOf(fact);
                          if (i < 0) return;
                          if (value.isEmpty) {
                            batch.facts.removeAt(i);
                          } else {
                            batch.facts[i] = value;
                          }
                          lib.saveStory(project, scene);
                          refresh();
                        }),
                ),
              ),
      ],
    );
  }
}
