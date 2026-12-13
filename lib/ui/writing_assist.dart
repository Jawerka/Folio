part of 'studio.dart';

extension _WritingAssist on _StudioState {
  void onDraftChanged() {
    if (editor.text.isNotEmpty &&
        (suggestionRequest != null || ghostText.isNotEmpty)) {
      discardSuggestion();
    }
  }

  void discardSuggestion() {
    suggestionRequest?.close();
    suggestionRequest = null;
    suggestion.value = '';
  }

  void acceptSuggestion() {
    final text = ghostText;
    if (text.isEmpty || editor.text.isNotEmpty) return;
    discardSuggestion();
    editor.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    focus.requestFocus();
  }

  Future<void> suggestMove(Project owner, Story scene) async {
    discardSuggestion();
    final api = Api();
    suggestionRequest = api;
    try {
      final settings = Preferences.from(prefs.toJson());
      final key = await prepareLlm(api, settings);
      if (suggestionRequest != api) return;
      final messages = await buildMessages(
        lib,
        owner,
        scene,
        settings,
        playerTask:
            'Suggest one plausible next move in the first person as the player character. Use one or two short sentences. Return only the text to put in the player’s message. Do not include a speaker label or commentary.',
      );
      if (suggestionRequest != api) return;
      final result =
          (await api.complete(settings.connection, key, messages).join())
              .trim();
      if (mounted &&
          suggestionRequest == api &&
          prefs.autoSuggest &&
          editor.text.isEmpty &&
          selectedProject == owner &&
          selectedStory == scene &&
          section == Section.chat) {
        suggestion.value = result;
      }
    } catch (e) {
      if (mounted && suggestionRequest == api) {
        notify(
          '${t('Автопредложение недоступно', 'Suggestion unavailable')} · $e',
        );
      }
    } finally {
      if (suggestionRequest == api) suggestionRequest = null;
      api.close();
    }
  }

  Widget writingMenu(BuildContext c, EditableTextState field) {
    final items = field.contextMenuButtonItems;
    if (!prefs.writingTools || busy) {
      return AdaptiveTextSelectionToolbar.buttonItems(
        anchors: field.contextMenuAnchors,
        buttonItems: items,
      );
    }
    final controller = field.widget.controller;
    final selection = controller.selection;
    final click = field.renderEditable.lastSecondaryTapDownPosition;
    final insertion = click == null
        ? selection
        : TextSelection.collapsed(
            offset: field.renderEditable.getPositionForPoint(click).offset,
          );
    ContextMenuButtonItem action(bool rewrite) => ContextMenuButtonItem(
      label: rewrite ? t('Переписать', 'Rewrite') : t('Написать', 'Write'),
      onPressed: () {
        field.hideToolbar();
        guard(
          () => assistDraft(
            field.context,
            controller,
            rewrite ? selection : insertion,
            rewrite: rewrite,
          ),
        );
      },
    );
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: field.contextMenuAnchors,
      buttonItems: [
        ...items,
        if (selection.isValid && !selection.isCollapsed) action(true),
        action(false),
      ],
    );
  }

  Future<void> assistDraft(
    BuildContext source,
    TextEditingController controller,
    TextSelection selection, {
    required bool rewrite,
  }) async {
    if (!prefs.writingTools || busy) return;
    final owner = project, scene = story, original = controller.text;
    final range = selection.isValid
        ? selection
        : TextSelection.collapsed(offset: original.length);
    if (range.end > original.length || (rewrite && range.isCollapsed)) return;
    final start = rewrite ? range.start : range.extentOffset;
    final end = rewrite ? range.end : start;
    discardSuggestion();
    final result = await showDialog<String>(
      context: source,
      builder: (_) => _WritingSheet(
        rewrite: rewrite,
        selected: original.substring(start, end),
        generate: (api, instruction, previous) async {
          final settings = Preferences.from(prefs.toJson());
          final key = await prepareLlm(api, settings);
          final task = playerWritingTask(
            before: original.substring(0, start),
            selection: original.substring(start, end),
            after: original.substring(end),
            instruction: instruction,
            previous: previous,
            rewrite: rewrite,
          );
          final messages = await buildMessages(
            lib,
            owner,
            scene,
            settings,
            draft: '$original\n$instruction',
            playerTask: task,
          );
          return playerWritingOptions(
            await api.stringList(settings, key, messages),
          );
        },
      ),
    );
    if (result == null ||
        !mounted ||
        !source.mounted ||
        scene != selectedStory ||
        owner != selectedProject ||
        original != controller.text) {
      return;
    }
    controller.value = TextEditingValue(
      text: original.replaceRange(start, end, result),
      selection: TextSelection.collapsed(offset: start + result.length),
    );
  }
}

class _WritingSheet extends StatefulWidget {
  const _WritingSheet({
    required this.rewrite,
    required this.selected,
    required this.generate,
  });
  final bool rewrite;
  final String selected;
  final Future<List<String>> Function(Api, String, String) generate;
  @override
  State<_WritingSheet> createState() => _WritingSheetState();
}

class _WritingSheetState extends State<_WritingSheet> {
  final request = TextEditingController();
  List<String> options = [];
  int chosen = 0;
  String error = '';
  Api? pending;
  @override
  void initState() {
    super.initState();
    if (widget.rewrite) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) generate();
      });
    }
  }

  Future<void> generate() async {
    if (pending != null ||
        (!widget.rewrite && request.text.trim().isEmpty && options.isEmpty)) {
      return;
    }
    final api = Api();
    setState(() {
      pending = api;
      error = '';
    });
    try {
      final result = await widget.generate(
        api,
        request.text.trim(),
        options.isEmpty ? '' : options[chosen],
      );
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      setState(() {
        options = result;
        chosen = 0;
      });
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      api.close();
      if (mounted) setState(() => pending = null);
    }
  }

  @override
  void dispose() {
    pending?.close();
    request.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) {
    final waiting = pending != null;
    final label = options.isEmpty
        ? c.t('Задание', 'Request')
        : c.t('Уточнение', 'Refinement');
    return Sheet(
      widget.rewrite ? c.t('Переписать', 'Rewrite') : c.t('Написать', 'Write'),
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.rewrite) ...[
            Text(
              c.t('Выделенный фрагмент', 'Selected passage'),
              style: TextStyle(color: c.muted),
            ),
            const SizedBox(height: 4),
            SelectableText(widget.selected, maxLines: 4),
            const SizedBox(height: 16),
          ],
          if (options.isNotEmpty) ...[
            for (final (i, option) in options.indexed)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                selected: chosen == i,
                onTap: waiting ? null : () => setState(() => chosen = i),
                leading: Icon(
                  chosen == i
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                ),
                title: Text(option),
              ),
            const SizedBox(height: 12),
          ],
          TextField(
            controller: request,
            autofocus: !widget.rewrite,
            minLines: 2,
            maxLines: 6,
            readOnly: waiting,
            decoration: InputDecoration(
              labelText: label,
              alignLabelWithHint: true,
              suffixIcon: ExpandTextButton(label, request, enabled: !waiting),
            ),
          ),
          if (waiting)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: LinearProgressIndicator(),
            ),
          if (error.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: SelectableText(
                error,
                style: TextStyle(color: Theme.of(c).colorScheme.error),
              ),
            ),
        ],
      ),
      width: 900,
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: Text(c.t('Отмена', 'Cancel')),
        ),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: request,
          builder: (_, v, _) => OutlinedButton(
            onPressed:
                waiting ||
                    (!widget.rewrite &&
                        v.text.trim().isEmpty &&
                        options.isEmpty)
                ? null
                : generate,
            child: Text(
              options.isEmpty
                  ? c.t('Предложить', 'Generate')
                  : c.t('Ещё вариант', 'Try again'),
            ),
          ),
        ),
        if (options.isNotEmpty)
          FilledButton(
            onPressed: waiting ? null : () => Navigator.pop(c, options[chosen]),
            child: Text(
              widget.rewrite
                  ? c.t('Заменить', 'Replace')
                  : c.t('Вставить', 'Insert'),
            ),
          ),
      ],
    );
  }
}
