part of 'studio.dart';

extension _Conversation on _StudioState {
  Future<void> attach() async {
    final id = draftKey, owner = project, target = story;
    final files = await openFiles(
      acceptedTypeGroups: [
        XTypeGroup(
          label: t('Изображения и видео', 'Images and videos'),
          extensions: const [
            'png',
            'jpg',
            'jpeg',
            'webp',
            'gif',
            'mp4',
            'm4v',
            'webm',
            'mov',
            'mkv',
            'avi',
          ],
        ),
      ],
    );
    if (files.isEmpty) return;
    for (final file in files) {
      final item = await lib.importMedia(owner, File(file.path));
      if (!widget.projects.contains(owner) || !owner.stories.contains(target)) {
        return;
      }
      pending.putIfAbsent(id, () => []).add(item);
    }
    refresh();
  }

  Future<void> preview(Project owner, Attachment item) async {
    final file = lib.media(owner, item);
    if (item.video) {
      await Process.start('rundll32.exe', [
        'url.dll,FileProtocolHandler',
        file.path,
      ]);
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (c) => Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 980, maxHeight: 800),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(
                  item.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: ToolIcon(
                  Icons.close,
                  c.t('Закрыть', 'Close'),
                  () => Navigator.pop(c),
                ),
              ),
              Flexible(
                child: InteractiveViewer(
                  minScale: .5,
                  maxScale: 6,
                  child: Image.file(
                    file,
                    fit: BoxFit.contain,
                    errorBuilder: (_, _, _) =>
                        Text(c.t('Файл недоступен', 'File unavailable')),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> send({bool retry = false, Turn? regenerate}) async {
    if (busy) return;
    final owner = project, target = story, s = Preferences.from(prefs.toJson());
    final showReplyStart =
        regenerate == null &&
        scroll.hasClients &&
        scroll.position.extentAfter <= 140;
    final previousOffset = scroll.hasClients ? scroll.offset : null;
    if (!retry && regenerate == null) {
      final text = editor.text.trim(), files = List.of(attachments);
      if (text.isEmpty && files.isEmpty) return;
      target.turns.add(
        Turn('user', text, files: files, author: lib.playerFor(target).name),
      );
      try {
        lib.saveStory(owner, target);
      } catch (_) {
        target.turns.removeLast();
        rethrow;
      }
      writer.keep();
      editor.clear();
      drafts.remove(draftKey);
      pending.remove(draftKey);
    }
    if (regenerate == null &&
        (target.turns.isEmpty || target.turns.last.role != 'user')) {
      return;
    }
    final index = regenerate == null
        ? target.turns.length
        : target.turns.indexOf(regenerate);
    if (index < 0) return;
    writer.keep();
    discardSuggestion();
    if (!retry && regenerate == null) focus.requestFocus();
    final api = Api();
    Turn? completed;
    refresh(() {
      if (regenerate == null) readingReply = showReplyStart ? index : null;
      replacing = regenerate;
      running = api;
      busyStory = storyKey(owner, target);
      responseText.value = '';
      activity = t('Пишет…', 'Writing…');
    });
    if (showReplyStart) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            selectedStory != target ||
            section != Section.chat ||
            readingReply != index ||
            !scroll.hasClients ||
            !historyItems.isAttached ||
            (scroll.offset - previousOffset!).abs() > 1) {
          return;
        }
        final row = historyRow(target, index);
        if (row < 0 || row >= historyItems.numberOfItems) return;
        final start = historyItems.getOffsetToReveal(row, 0) - 12;
        if (start.isFinite) {
          final position = scroll.position;
          scroll.jumpTo(
            start.clamp(position.minScrollExtent, position.maxScrollExtent),
          );
        }
      });
    }

    try {
      final key = await prepareLlm(api, s);
      if (running != api) return;
      final messages = await buildMessages(
        lib,
        owner,
        target,
        s,
        before: index,
      );
      if (index == 0) {
        messages.add({
          'role': 'user',
          'content': 'Begin this roleplay scene in character.',
        });
      }
      if (running != api) return;
      await for (final token in api.complete(s.connection, key, messages)) {
        if (running != api) return;
        appendResponseToken(token, historyRow(target, index));
      }
      if (running == api) {
        if (regenerate != null) {
          amend(owner, target, regenerate, responseText.value);
          completed = regenerate;
        } else {
          completed = Turn('assistant', responseText.value);
          appendTurn(owner, target, completed);
        }
      }
    } catch (e) {
      if (running == api) rethrow;
    } finally {
      api.close();
      if (running == api) {
        refresh(() {
          if (selectedStory == target &&
              readingReply == index &&
              target.turns.length <= index) {
            readingReply = null;
          }
          replacing = null;
          running = null;
          busyStory = '';
          responseText.value = '';
        });
      }
    }
    if (target.turns.isNotEmpty &&
        owner.memoryEvery > 0 &&
        target.turns.length - target.covered >= owner.memoryEvery) {
      await gather(owner, target, automatic: true);
    }
    if (mounted &&
        completed != null &&
        target.turns.lastOrNull == completed &&
        selectedStory == target &&
        selectedProject == owner &&
        section == Section.chat &&
        prefs.autoSuggest &&
        editor.text.isEmpty &&
        !busy) {
      unawaited(suggestMove(owner, target));
    }
  }

  void stop() {
    final api = running;
    if (api == null) return;
    if (replacing == null && responseText.value.trim().isNotEmpty) {
      for (final owner in widget.projects) {
        final target = owner.stories
            .where((s) => storyKey(owner, s) == busyStory)
            .firstOrNull;
        if (target != null) {
          appendTurn(owner, target, Turn('assistant', responseText.value));
          break;
        }
      }
    }
    api.close();
    refresh(() {
      if (selectedStory != null && readingReply == story.turns.length) {
        readingReply = null;
      }
      replacing = null;
      running = null;
      busyStory = '';
      responseText.value = '';
    });
  }

  Future<void> generate({
    Turn? at,
    Story? scene,
    Attachment? replaceFile,
  }) async {
    if (busy) return;
    final owner = project, target = scene ?? story;
    final anchor = at ?? target.turns.lastOrNull;
    final previous =
        replaceFile ??
        anchor?.files.where((f) => f.prompt.isNotEmpty).lastOrNull;
    final settings = Preferences.from(prefs.toJson());
    final config = await showDialog<_IllustrationRequest>(
      context: context,
      builder: (c) => _ImagePrompt(
        initial: previous?.prompt ?? anchor?.text ?? '',
        translate: (api, prompt) async {
          if (previous != null &&
              previous.prompt == prompt &&
              previous.sdPrompt.isNotEmpty) {
            return previous.sdPrompt;
          }
          return translateImagePrompt(prompt, (messages) async {
            final key = await prepareLlm(api, settings);
            return api.stringList(settings, key, messages);
          });
        },
        suggest: (api) async {
          final key = await prepareLlm(api, settings);
          final messages = await buildMessages(
            lib,
            owner,
            target,
            settings,
            before: anchor == null ? null : target.turns.indexOf(anchor) + 1,
          );
          messages.add({
            'role': 'user',
            'content':
                'Write a concise image-generation prompt in the language of the current scene. Describe the visible character, setting, composition and lighting. Output only the prompt.',
          });
          return api.complete(settings.connection, key, messages).join();
        },
      ),
    );
    if (config == null || busy) return;
    final api = Api();
    refresh(() {
      running = api;
      busyStory = storyKey(owner, target);
      activity = t('Рисует иллюстрацию…', 'Painting an illustration…');
      responseText.value = '';
    });
    try {
      final bytes = await api.illustrate(
        settings.sdUrl,
        config.sdPrompt,
        width: config.width,
        height: config.height,
      );
      if (running != api) return;
      final item = Attachment(
        '${newId()}.png',
        t('Иллюстрация сцены', 'Scene illustration'),
        prompt: config.prompt,
        sdPrompt: config.sdPrompt,
      );
      await lib.media(owner, item).writeAsBytes(bytes, flush: true);
      if (running != api) {
        await lib.media(owner, item).delete();
        return;
      }
      final post = anchor ?? Turn('assistant', '', imageOnly: true);
      final oldFiles = List.of(post.files), summary = target.summary;
      if (replaceFile == null) {
        post.files.add(item);
      } else {
        post.files[post.files.indexOf(replaceFile)] = item;
      }
      try {
        if (anchor == null) {
          appendTurn(owner, target, post);
        } else {
          final index = target.turns.indexOf(anchor);
          if (summary != null && index > 0 && index < summary.end) {
            target.summary = null;
          }
          lib.saveStory(owner, target);
        }
      } catch (_) {
        target.summary = summary;
        post.files
          ..clear()
          ..addAll(oldFiles);
        await lib.media(owner, item).delete();
        rethrow;
      }
      if (replaceFile != null) await cleanMedia(owner, replaceFile);
    } catch (e) {
      if (running == api) rethrow;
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

  Widget hero() {
    final scaler = MediaQuery.textScalerOf(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(15),
      child: Container(
        height:
            (scaler.scale(32) * 2.26 +
                    scaler.scale(12) * 1.5 +
                    scaler.scale(10) * 1.5 +
                    44)
                .clamp(161.0, double.infinity),
        decoration: const BoxDecoration(color: Color(0xff302a49)),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (project.starter)
              Image.asset(
                'assets/observatory.jpg',
                fit: BoxFit.cover,
                alignment: const Alignment(0, .15),
              )
            else if (project.portrait.isNotEmpty)
              Image.file(
                lib.portrait(project),
                fit: BoxFit.cover,
                alignment: const Alignment(0, -.55),
                errorBuilder: (_, _, _) => const SizedBox(),
              ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    Color(0xd51b172e),
                    Color(0x671e1b34),
                    Color(0x161b1828),
                  ],
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                ),
              ),
            ),
            Positioned(
              right: 8,
              top: 8,
              child: Material(
                color: const Color(0x70312d3c),
                borderRadius: BorderRadius.circular(9),
                child: ToolIcon(
                  Icons.edit_outlined,
                  t('Переименовать историю', 'Rename story'),
                  () => guard(renameStory),
                  color: Colors.white,
                ),
              ),
            ),
            Positioned(
              left: 22,
              right: 40,
              bottom: 17,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.auto_stories_outlined,
                        size: 14,
                        color: Color(0xffe6d9fc),
                      ),
                      const SizedBox(width: 7),
                      Text(
                        t('История', 'Story').toUpperCase(),
                        style: const TextStyle(
                          color: Color(0xffeee5ff),
                          fontSize: 10,
                          letterSpacing: 2.1,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Text(
                    story.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: 'Spectral',
                      color: Colors.white,
                      fontSize: 32,
                      height: 1.13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    project.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xffe1dbeb),
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget bubble(Turn turn, {bool streaming = false}) {
    final user = turn.role == 'user';
    final clock = MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay.fromDateTime(turn.time),
      alwaysUse24HourFormat: true,
    );
    final content = Container(
      padding: const EdgeInsets.fromLTRB(15, 12, 15, 13),
      decoration: BoxDecoration(
        color: user ? context.tint : context.raised,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(
          color: user ? context.accent.withValues(alpha: .21) : context.line,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  turn.author ??
                      (user
                          ? lib.playerFor(story).name
                          : project.character.name),
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: user ? context.ink : context.accent,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 9),
              Text(
                clock,
                style: TextStyle(color: context.muted, fontSize: 10.5),
              ),
              if (!streaming && turn.text.isNotEmpty) copyButton(turn.text),
              if (!streaming) postMenu(turn),
            ],
          ),
          if (turn.text.isNotEmpty && !turn.imageOnly)
            Padding(
              padding: const EdgeInsets.only(top: 7),
              child: MarkdownBody(
                data: turn.text,
                selectable: !streaming,
                sizedImageBuilder: (cfg) =>
                    Text(cfg.alt ?? '', style: TextStyle(color: context.muted)),
                styleSheet: MarkdownStyleSheet.fromTheme(Theme.of(context))
                    .copyWith(
                      p: TextStyle(
                        fontFamily: user ? 'Inter' : 'Spectral',
                        fontSize: user ? prefs.font - 1 : prefs.font + 1,
                        height: 1.48,
                        color: context.ink,
                      ),
                      em: TextStyle(
                        color: context.muted,
                        fontStyle: FontStyle.italic,
                      ),
                      blockSpacing: 8,
                    ),
              ),
            ),
          for (final file in turn.files)
            Padding(
              padding: const EdgeInsets.only(top: 9),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  InkWell(
                    onTap: () => guard(() => preview(project, file)),
                    child: file.video
                        ? Chip(
                            avatar: const Icon(
                              Icons.play_circle_outline,
                              size: 18,
                            ),
                            label: Text(
                              file.label,
                              overflow: TextOverflow.ellipsis,
                            ),
                          )
                        : ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: SizedBox(
                              height: 230,
                              child: Image.file(
                                lib.media(project, file),
                                cacheHeight:
                                    (230 *
                                            MediaQuery.devicePixelRatioOf(
                                              context,
                                            ))
                                        .ceil(),
                                fit: BoxFit.contain,
                                errorBuilder: (_, _, _) => Text(file.label),
                              ),
                            ),
                          ),
                  ),
                  if (file.prompt.isNotEmpty)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ToolIcon(
                          Icons.refresh,
                          t('Перерисовать иллюстрацию', 'Redraw illustration'),
                          busy
                              ? null
                              : () => guard(
                                  () => generate(at: turn, replaceFile: file),
                                ),
                        ),
                        ToolIcon(
                          Icons.delete_outline,
                          t('Удалить иллюстрацию', 'Delete illustration'),
                          busy
                              ? null
                              : () => guard(
                                  () =>
                                      deletePicture(project, story, turn, file),
                                ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        mainAxisAlignment: user
            ? MainAxisAlignment.end
            : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!user) ...[
            portrait(size: 28, radius: 9),
            const SizedBox(width: 9),
          ],
          Flexible(child: content),
          if (user) const SizedBox(width: 2),
        ],
      ),
    );
  }

  Widget composer() {
    final moves = writer.active ? writer.moves : suggestion;
    void accept() {
      if (writer.active) {
        writer.keep();
        focus.requestFocus();
      } else {
        acceptSuggestion();
      }
    }

    void dismiss() => writer.active ? writer.cancel() : discardSuggestion();
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(11),
      borderSide: BorderSide(color: context.line),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 10),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1160),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
              decoration: BoxDecoration(
                color: context.raised,
                borderRadius: BorderRadius.circular(15),
                border: Border.all(color: context.line),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (attachments.isNotEmpty)
                    SizedBox(
                      height: 40,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: [
                          for (final f in attachments)
                            Padding(
                              padding: const EdgeInsets.only(right: 5),
                              child: InputChip(
                                label: Text(
                                  f.label,
                                  style: const TextStyle(fontSize: 11),
                                ),
                                onDeleted: () =>
                                    refresh(() => attachments.remove(f)),
                              ),
                            ),
                        ],
                      ),
                    ),
                  CallbackShortcuts(
                    bindings: {
                      if (writer.active)
                        const SingleActivator(LogicalKeyboardKey.escape):
                            dismiss,
                      ...moves.shortcuts(accept, dismiss),
                    },
                    child: Focus(
                      onKeyEvent: (node, e) {
                        if (e is KeyDownEvent &&
                            (e.logicalKey == LogicalKeyboardKey.enter ||
                                e.logicalKey ==
                                    LogicalKeyboardKey.numpadEnter) &&
                            !HardwareKeyboard.instance.isShiftPressed &&
                            !editor.value.composing.isValid) {
                          guard(send);
                          return KeyEventResult.handled;
                        }
                        return KeyEventResult.ignored;
                      },
                      child: TextField(
                        controller: editor,
                        focusNode: focus,
                        contextMenuBuilder: writingMenu,
                        minLines: 1,
                        maxLines: 5,
                        style: TextStyle(fontSize: prefs.font - 1),
                        decoration: InputDecoration(
                          filled: true,
                          fillColor: context.raised,
                          enabledBorder: moves.count == 0
                              ? border
                              : border.copyWith(
                                  borderSide: BorderSide(
                                    color: context.accent,
                                    width: 1.6,
                                  ),
                                ),
                          focusedBorder: border.copyWith(
                            borderSide: BorderSide(
                              color: context.accent,
                              width: 1.8,
                            ),
                          ),
                          hintMaxLines: ghostText.isEmpty ? 1 : 3,
                          hintText: ghostText.isNotEmpty
                              ? ghostText
                              : t('Продолжить историю…', 'Continue the story…'),
                          hintStyle: TextStyle(
                            color: ghostText.isEmpty
                                ? context.muted
                                : Theme.of(context).brightness ==
                                      Brightness.dark
                                ? const Color(0xffa4a4a4)
                                : const Color(0xff676767),
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 11,
                            vertical: 10,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  LayoutBuilder(
                    builder: (c, constraints) {
                      final left = Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ToolIcon(
                            Icons.attach_file_rounded,
                            t(
                              'Прикрепить изображение или видео',
                              'Attach an image or video',
                            ),
                            () => guard(attach),
                          ),
                          ToolIcon(
                            Icons.auto_awesome_outlined,
                            t('Иллюстрировать сцену', 'Illustrate scene'),
                            busy ? null : () => guard(generate),
                          ),
                          ToolIcon(
                            Icons.compress_rounded,
                            story.canCompress
                                ? t('Сжать контекст', 'Compress context')
                                : story.summary == null
                                ? t(
                                    'Сжать контекст · нужно 4 сообщения',
                                    'Compress context · requires 4 messages',
                                  )
                                : t(
                                    'Все предыдущие реплики уже сжаты',
                                    'Earlier messages are already compressed',
                                  ),
                            busy || !story.canCompress
                                ? null
                                : () => guard(compressChat),
                          ),
                        ],
                      );
                      final right = Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (prefs.writingTools)
                            ToolIcon(
                              Icons.edit_rounded,
                              t(
                                'Помощник письма (Ctrl+Q)',
                                'Writing assistant (Ctrl+Q)',
                              ),
                              busy ? null : () => writer.open(),
                              color: context.ink,
                            ),
                          ExpandTextButton(
                            t('Черновик сообщения', 'Message draft'),
                            editor,
                            contextMenuBuilder: writingMenu,
                            suggestion: suggestion,
                            writer: prefs.writingTools ? writer : null,
                            dismissSuggestion: discardSuggestion,
                          ),
                          ToolIcon(
                            Icons.vertical_align_bottom_rounded,
                            t('К последнему сообщению', 'Jump to latest'),
                            () => bottom(force: true),
                          ),
                          if (running != null && busyStory == draftKey)
                            IconButton.filled(
                              onPressed: () => guard(stop),
                              tooltip: t('Остановить', 'Stop'),
                              icon: const Icon(Icons.stop_rounded, size: 19),
                            )
                          else
                            ValueListenableBuilder<TextEditingValue>(
                              valueListenable: editor,
                              builder: (_, v, _) => IconButton.filled(
                                onPressed:
                                    busy ||
                                        (v.text.trim().isEmpty &&
                                            attachments.isEmpty)
                                    ? null
                                    : () => guard(send),
                                tooltip: t('Отправить', 'Send'),
                                icon: const Icon(
                                  Icons.arrow_upward_rounded,
                                  size: 20,
                                ),
                              ),
                            ),
                        ],
                      );
                      final center = MoveSuggestionBar(
                        moves,
                        focus: focus,
                        accept: accept,
                      );
                      final width = constraints.maxWidth;
                      if (moves.visible && width < 565) {
                        return Column(
                          children: [
                            center,
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [left, right],
                            ),
                          ],
                        );
                      }
                      if (moves.visible && width >= 640) {
                        return Row(
                          children: [
                            Expanded(
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: left,
                              ),
                            ),
                            center,
                            Expanded(
                              child: Align(
                                alignment: Alignment.centerRight,
                                child: right,
                              ),
                            ),
                          ],
                        );
                      }
                      return Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [left, if (moves.visible) center, right],
                      );
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Flexible(
                  child: InkWell(
                    onTap: () => guard(() => settings(true)),
                    borderRadius: BorderRadius.circular(6),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 3,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.memory, size: 13, color: context.accent),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              prefs.connection.autoModel &&
                                      !prefs.connection.confirmed
                                  ? t(
                                      'Автовыбор модели',
                                      'Automatic model selection',
                                    )
                                  : prefs.connection.model,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10.5,
                                color: context.muted,
                              ),
                            ),
                          ),
                          Icon(
                            Icons.expand_more,
                            size: 13,
                            color: context.muted,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  t('Shift + Enter · новая строка', 'Shift + Enter · new line'),
                  style: TextStyle(fontSize: 10, color: context.muted),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget conversation() {
    final summary = story.summary;
    final showSources =
        summary != null && expandedSummary == summary && showSummarySources;
    final entries = summary == null
        ? story.turns
        : <Object>[
            story.turns.first,
            summary,
            if (showSources) ...story.turns.getRange(1, summary.end),
            ...story.turns.skip(summary.end),
          ];
    final showBusy =
        running != null && busyStory == draftKey && replacing == null;
    final retryable = !busy && story.turns.lastOrNull?.role == 'user';
    final rowVersions = <Object>[
      story.title,
      story.turns.firstOrNull?.time ?? '',
      for (final item in entries)
        if (item is Turn)
          (item, item.text, item.files.length, item == replacing)
        else
          (summary, summary == expandedSummary, showSources),
      if (showBusy || retryable) (showBusy, activity),
    ];
    return Column(
      children: [
        Expanded(
          child: Stack(
            fit: StackFit.expand,
            children: [
              LayoutBuilder(
                builder: (_, viewport) {
                  final anchor = readingReply;
                  final anchoredRow =
                      anchor != null &&
                          (anchor == story.turns.length - 1 &&
                                  story.turns.last.role == 'assistant' ||
                              anchor == story.turns.length && showBusy)
                      ? historyRow(story, anchor)
                      : -1;
                  final versions = [...rowVersions];
                  if (anchoredRow >= 0 && anchoredRow < versions.length) {
                    versions[anchoredRow] = (
                      versions[anchoredRow],
                      viewport.maxHeight,
                    );
                  }
                  return HistoryScrollbar(
                    key: ObjectKey(story),
                    scroll: scroll,
                    items: historyItems,
                    appearance: (
                      prefs.font,
                      lib.playerFor(story).name,
                      project.character.name,
                      Localizations.localeOf(context),
                      MediaQuery.textScalerOf(context),
                      Theme.of(context).textTheme,
                    ),
                    rowVersions: versions,
                    child: SuperListView.builder(
                      key: ValueKey(draftKey),
                      controller: scroll,
                      listController: historyItems,
                      extentPrecalculationPolicy: measureHistory,
                      primary: false,
                      padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
                      itemCount: rowVersions.length,
                      itemBuilder: (c, index) {
                        Widget part;
                        if (index == 0) {
                          part = hero();
                        } else if (index == 1) {
                          part = Padding(
                            padding: const EdgeInsets.symmetric(vertical: 17),
                            child: Row(
                              children: [
                                Expanded(child: Divider(color: c.line)),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                  child: Text(
                                    story.turns.isEmpty
                                        ? t(
                                            'Начало истории',
                                            'Beginning of the story',
                                          )
                                        : MaterialLocalizations.of(
                                            c,
                                          ).formatMediumDate(
                                            story.turns.first.time,
                                          ),
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      color: c.muted,
                                    ),
                                  ),
                                ),
                                Expanded(child: Divider(color: c.line)),
                              ],
                            ),
                          );
                        } else if (index == 3 && summary != null) {
                          part = summaryNotice(summary);
                        } else if (index < entries.length + 2) {
                          final turn = entries[index - 2] as Turn;
                          part = turn == replacing
                              ? ValueListenableBuilder<String>(
                                  valueListenable: responseText,
                                  builder: (_, text, _) => text.isEmpty
                                      ? bubble(turn)
                                      : bubble(
                                          Turn(
                                            turn.role,
                                            text,
                                            files: turn.files,
                                            time: turn.time,
                                            author: turn.author,
                                          ),
                                          streaming: true,
                                        ),
                                )
                              : KeyedSubtree(
                                  key: ObjectKey(turn),
                                  child: bubble(turn),
                                );
                        } else if (retryable) {
                          part = Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton.icon(
                              onPressed: () => guard(() => send(retry: true)),
                              icon: const Icon(Icons.refresh, size: 15),
                              label: Text(t('Получить ответ', 'Get a reply')),
                            ),
                          );
                        } else {
                          part = ValueListenableBuilder<String>(
                            valueListenable: responseText,
                            builder: (_, text, _) => text.isNotEmpty
                                ? bubble(
                                    Turn('assistant', text),
                                    streaming: true,
                                  )
                                : Row(
                                    children: [
                                      const SizedBox.square(
                                        dimension: 14,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Text(activity),
                                    ],
                                  ),
                          );
                        }
                        return Center(
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: 900,
                              minHeight: index == anchoredRow
                                  ? (viewport.maxHeight - 20).clamp(
                                      0.0,
                                      double.infinity,
                                    )
                                  : 0,
                            ),
                            child: index == anchoredRow
                                ? Align(
                                    alignment: Alignment.topLeft,
                                    heightFactor: 1,
                                    child: part,
                                  )
                                : part,
                          ),
                        );
                      },
                    ),
                  );
                },
              ),
              Positioned(
                left: 20,
                right: 20,
                bottom: 0,
                child: ListenableBuilder(
                  listenable: writer,
                  builder: (_, _) => writer.panelOpen
                      ? Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 1160),
                            child: WritingPromptPanel(writer, focus),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
              ),
            ],
          ),
        ),
        ListenableBuilder(
          listenable: composerChanges,
          builder: (_, _) => composer(),
        ),
      ],
    );
  }
}

typedef _IllustrationRequest = ({
  String prompt,
  String sdPrompt,
  int width,
  int height,
});

class _ImagePrompt extends StatefulWidget {
  const _ImagePrompt({
    required this.initial,
    required this.suggest,
    required this.translate,
  });
  final String initial;
  final Future<String> Function(Api) suggest;
  final Future<String> Function(Api, String) translate;
  @override
  State<_ImagePrompt> createState() => _ImagePromptState();
}

class _ImagePromptState extends State<_ImagePrompt> {
  final api = Api();
  late final text = TextEditingController(text: widget.initial);
  int shape = 0;
  bool suggesting = false, translating = false;
  bool get busy => suggesting || translating;
  String error = '';
  @override
  void dispose() {
    api.close();
    text.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    final prompt = text.text.trim();
    if (busy || prompt.isEmpty) return;
    setState(() {
      translating = true;
      error = '';
    });
    try {
      final english = await widget.translate(api, prompt);
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      Navigator.pop(context, (
        prompt: prompt,
        sdPrompt: english,
        width: [1024, 640, 768][shape],
        height: [640, 1024, 768][shape],
      ));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        translating = false;
        error = e is FormatException
            ? context.t(
                'Модель вернула неполный перевод. Попробуйте ещё раз или введите описание по-английски.',
                'The translation was incomplete. Try again or enter an English prompt.',
              )
            : context.t('Ошибка перевода · $e', 'Translation failed · $e');
      });
    }
  }

  @override
  Widget build(BuildContext c) => Sheet(
    c.t('Иллюстрация сцены', 'Scene illustration'),
    Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: text,
          readOnly: busy,
          minLines: 3,
          maxLines: 7,
          decoration: InputDecoration(
            labelText: c.t('Описание для генератора', 'Image prompt'),
            suffixIcon: ExpandTextButton(
              c.t('Описание для генератора', 'Image prompt'),
              text,
              enabled: !busy,
            ),
            helperText: c.t(
              'Русский текст будет переведён на английский для SD.',
              'Russian text is translated into English for SD.',
            ),
            helperMaxLines: 2,
          ),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: busy
                ? null
                : () async {
                    setState(() {
                      suggesting = true;
                      error = '';
                    });
                    try {
                      final result = await widget.suggest(api);
                      if (mounted) text.text = result;
                    } catch (e) {
                      if (mounted) error = e.toString();
                    } finally {
                      if (mounted) setState(() => suggesting = false);
                    }
                  },
            icon: const Icon(Icons.auto_awesome, size: 16),
            label: Text(
              suggesting
                  ? c.t('Модель описывает сцену…', 'Describing the scene…')
                  : c.t('Составить по истории', 'Describe from story'),
            ),
          ),
        ),
        const SizedBox(height: 6),
        DropdownButtonFormField<int>(
          initialValue: shape,
          decoration: InputDecoration(labelText: c.t('Формат', 'Format')),
          items: [
            DropdownMenuItem(
              value: 0,
              child: Text(
                c.t('Альбомный · 1024 × 640', 'Landscape · 1024 × 640'),
              ),
            ),
            DropdownMenuItem(
              value: 1,
              child: Text(c.t('Портрет · 640 × 1024', 'Portrait · 640 × 1024')),
            ),
            DropdownMenuItem(
              value: 2,
              child: Text(c.t('Квадрат · 768 × 768', 'Square · 768 × 768')),
            ),
          ],
          onChanged: busy ? null : (v) => setState(() => shape = v!),
        ),
        if (error.isNotEmpty) SelectableText(error),
      ],
    ),
    width: 1000,
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(c),
        child: Text(c.t('Отмена', 'Cancel')),
      ),
      FilledButton.icon(
        onPressed: busy ? null : submit,
        icon: const Icon(Icons.auto_awesome, size: 16),
        label: Text(
          translating
              ? c.t('Переводим для SD…', 'Translating for SD…')
              : c.t('Нарисовать', 'Generate'),
        ),
      ),
    ],
  );
}
