part of 'studio.dart';

extension _WritingAssist on _StudioState {
  void onDraftChanged() {
    if (editor.text.isNotEmpty && suggestion.visible) {
      discardSuggestion();
    }
  }

  void discardSuggestion() {
    suggestionRequest?.close();
    suggestionRequest = null;
    suggestion.clear();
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
    if (writer.active ||
        suggestionRequest != null ||
        !prefs.autoSuggest ||
        editor.text.isNotEmpty ||
        selectedProject != owner ||
        selectedStory != scene ||
        section != Section.chat) {
      return;
    }
    final api = Api();
    suggestionRequest = api;
    final previous = suggestion.recent.toList();
    suggestion.begin();
    try {
      final settings = Preferences.from(prefs.toJson());
      final key = await prepareLlm(api, settings);
      if (suggestionRequest != api) return;
      final task = [
        'Suggest one plausible next move in the first person as the player character. Use one or two short sentences. Return only the text to put in the player’s message. Do not include a speaker label or commentary.',
        if (previous.isNotEmpty) ...[
          'Offer a substantially different choice of action or dialogue. The following alternatives were only previewed and have not happened:',
          for (final option in previous) '- $option',
        ],
      ].join('\n');
      final messages = await buildMessages(
        lib,
        owner,
        scene,
        settings,
        playerTask: task,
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
        if (result.isEmpty) throw const FormatException('Empty suggestion');
        if (!suggestion.finish(result)) {
          suggestion.showNotice(
            t(
              'Модель повторила прежний вариант. Можно запросить ещё один.',
              'The model repeated a suggestion. You can try again.',
            ),
          );
        }
      }
    } catch (e) {
      if (mounted && suggestionRequest == api) {
        suggestion.finish();
        suggestion.showNotice(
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
        writer.open(
          selection: rewrite ? selection : insertion,
          replace: rewrite,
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

  Future<List<String>> generateWriting(
    Api api,
    String task,
    String draft,
  ) async {
    final owner = project, scene = story;
    final settings = Preferences.from(prefs.toJson());
    final key = await prepareLlm(api, settings);
    final messages = await buildMessages(
      lib,
      owner,
      scene,
      settings,
      draft: draft,
      playerTask: task,
    );
    return playerWritingOptions(await api.stringList(settings, key, messages));
  }
}
