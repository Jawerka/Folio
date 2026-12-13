part of 'studio.dart';

extension _ChatSummary on _StudioState {
  // The hero and date precede the chat. The summary sits just after its opener.
  int historyRow(Story scene, int index) {
    final summary = scene.summary;
    if (summary == null || index == 0) return index + 2;
    if (expandedSummary == summary && showSummarySources) return index + 3;
    return index < summary.end ? -1 : index - summary.end + 4;
  }

  void saveSummary(Project owner, Story scene, StorySummary value) {
    if (selectedStory == scene) discardSuggestion();
    final old = scene.summary;
    scene.summary = value;
    try {
      lib.saveStory(owner, scene);
    } catch (_) {
      scene.summary = old;
      rethrow;
    }
    refresh();
  }

  Future<void> compressChat() async {
    if (busy || !story.canCompress) return;
    final owner = project, scene = story, api = Api();
    final settings = Preferences.from(prefs.toJson());
    refresh(() {
      running = api;
      busyStory = draftKey;
      activity = t('Сжимаю контекст…', 'Compressing context…');
      responseText.value = '';
    });
    try {
      final key = await prepareLlm(api, settings);
      if (!mounted || running != api) return;
      final summary = await compressStory(lib, owner, scene, settings, (
        messages,
        limit,
      ) {
        if (!mounted || running != api) throw StateError('Cancelled');
        return api
            .complete(settings.connection, key, messages, maxTokens: limit)
            .join();
      });
      if (!mounted || running != api) return;
      saveSummary(owner, scene, summary);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            selectedStory != scene ||
            scene.summary != summary ||
            section != Section.chat ||
            !scroll.hasClients ||
            !historyItems.isAttached ||
            historyItems.numberOfItems <= 3) {
          return;
        }
        final visible = historyItems.visibleRange;
        if (visible == null || visible.$1 > 3 || visible.$2 < 3) {
          historyItems.jumpToItem(
            index: 3,
            scrollController: scroll,
            alignment: 0,
          );
        }
      });
    } catch (_) {
      if (mounted && running == api) rethrow;
    } finally {
      api.close();
      if (running == api) {
        refresh(() {
          running = null;
          busyStory = '';
        });
      }
    }
  }

  Widget summaryNotice(StorySummary summary) {
    final open = expandedSummary == summary;
    final owner = project, scene = story;
    final title = t('Сжатый контекст', 'Compressed context');
    void toggle() => refresh(() {
      expandedSummary = open ? null : summary;
      showSummarySources = false;
    });
    if (!open) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Align(
          alignment: Alignment.center,
          child: OutlinedButton.icon(
            onPressed: toggle,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 30),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              side: BorderSide(color: context.line),
              foregroundColor: context.muted,
              textStyle: const TextStyle(fontSize: 12),
            ),
            icon: const Icon(Icons.unfold_more_rounded, size: 15),
            label: Text(title),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Material(
        color: context.panel,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: context.line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: ListTile(
                    dense: true,
                    leading: Icon(
                      Icons.compress_rounded,
                      color: context.accent,
                    ),
                    title: Text(title),
                    subtitle: Text(
                      summary.end == 2
                          ? t('Система · сообщение 2', 'System · message 2')
                          : t(
                              'Система · сообщения 2–${summary.end}',
                              'System · messages 2–${summary.end}',
                            ),
                    ),
                    trailing: const Icon(Icons.expand_less),
                    onTap: toggle,
                  ),
                ),
                ToolIcon(
                  Icons.edit_outlined,
                  t('Изменить сводку', 'Edit summary'),
                  busy
                      ? null
                      : () => guard(() async {
                          final edited = await askText(
                            context,
                            t('Изменить сводку', 'Edit summary'),
                            t('Текст сводки', 'Summary text'),
                            initial: summary.text,
                            lines: 5,
                          );
                          if (edited == null ||
                              edited == summary.text ||
                              scene.summary != summary) {
                            return;
                          }
                          final updated = StorySummary(summary.end, edited);
                          saveSummary(owner, scene, updated);
                          refresh(() => expandedSummary = updated);
                        }),
                ),
                copyButton(summary.text),
                const SizedBox(width: 8),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(17, 0, 17, 6),
              child: SelectableText(
                summary.text,
                style: TextStyle(fontSize: prefs.font - 1, height: 1.45),
              ),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 17),
                ),
                onPressed: () =>
                    refresh(() => showSummarySources = !showSummarySources),
                icon: Icon(
                  showSummarySources ? Icons.expand_less : Icons.expand_more,
                  size: 16,
                ),
                label: Text(
                  showSummarySources
                      ? t('Скрыть исходные сообщения', 'Hide original messages')
                      : t(
                          'Показать исходные сообщения',
                          'Show original messages',
                        ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
