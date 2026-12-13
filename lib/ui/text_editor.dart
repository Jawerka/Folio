import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;
import 'package:markdown/markdown.dart' as md;
import 'design.dart';
import 'move_suggestions.dart';
import 'inline_writer.dart';

/// Only used for display. The card always retains the original source.
String cardPreviewHtml(String source) {
  final tree = html.parseFragment(
    md.markdownToHtml(source, extensionSet: md.ExtensionSet.gitHubFlavored),
  );
  for (final el in tree.querySelectorAll(
    'script,style,link,iframe,object,embed,video,audio,source,svg,form,meta,base',
  )) {
    el.remove();
  }
  for (final el in tree.querySelectorAll('img')) {
    el.replaceWith(dom.Text(el.attributes['alt'] ?? ''));
  }
  for (final el in tree.querySelectorAll('*')) {
    final style = el.attributes['style'];
    if (el.localName == 'start') {
      el.insertBefore(dom.Text('<START>'), el.firstChild);
    }
    el.attributes.removeWhere(
      (key, _) => !const {
        'colspan',
        'rowspan',
        'start',
        'reversed',
        'href',
      }.contains(key),
    );
    if (style != null) {
      final typography = style
          .split(';')
          .where(
            (rule) =>
                RegExp(
                  r'^\s*(text-align|font-style|font-weight|text-decoration|white-space|color|background-color)\s*:\s*[-\w# .,%()]+\s*$',
                  caseSensitive: false,
                ).hasMatch(rule) &&
                !rule.toLowerCase().contains('url('),
          )
          .join(';');
      if (typography.isNotEmpty) el.attributes['style'] = typography;
    }
  }
  return tree.outerHtml;
}

class _ParagraphBreaks extends md.EmptyBlockSyntax {
  const _ParagraphBreaks(this.record);
  final void Function(md.Line) record;
  @override
  md.Node? parse(md.BlockParser parser) {
    record(parser.current);
    return super.parse(parser);
  }
}

// Split only at top-level Markdown breaks, outside an enclosing HTML element.
// Each separator is retained verbatim so editing a paragraph preserves CRLF.
List<String> _pieces(String text) {
  final breaks = RegExp(r'\r?\n(?:[ \t]*\r?\n)+').allMatches(text).toList();
  if (breaks.isEmpty ||
      RegExp(r'^ {0,3}\[[^\]]+\]:', multiLine: true).hasMatch(text)) {
    return [text];
  }
  final lines = <md.Line, int>{};
  var offset = 0;
  for (final newline in RegExp(r'\r?\n').allMatches(text)) {
    lines[md.Line(text.substring(offset, newline.start))] = offset;
    offset = newline.end;
  }
  lines[md.Line(text.substring(offset))] = offset;
  final boundaries = <int>{};
  final parser = md.BlockParser(
    lines.keys.toList(),
    md.Document(extensionSet: md.ExtensionSet.gitHubFlavored),
  );
  parser.blockSyntaxes.insert(
    0,
    _ParagraphBreaks((line) => boundaries.add(lines[line]!)),
  );
  parser.parseLines();
  final elements = text.contains('<')
      ? html
            .parseFragment(text, generateSpans: true)
            .querySelectorAll('*')
            .where((e) => e.sourceSpan != null && e.endSourceSpan != null)
            .toList()
      : const <dom.Element>[];
  final result = <String>[];
  int start = 0;
  for (final match in breaks) {
    final blankStart = text.indexOf('\n', match.start) + 1;
    if (match.start == 0 ||
        match.end == text.length ||
        !boundaries.contains(blankStart) ||
        elements.any(
          (e) =>
              e.sourceSpan!.start.offset < match.start &&
              e.endSourceSpan!.end.offset > match.end,
        )) {
      continue;
    }
    result.addAll([text.substring(start, match.start), match.group(0)!]);
    start = match.end;
  }
  return [...result, text.substring(start)];
}

class CardMarkupField extends StatefulWidget {
  const CardMarkupField({
    super.key,
    required this.label,
    required this.initial,
    required this.onChanged,
    this.enabled = true,
  });
  final String label, initial;
  final bool enabled;
  final ValueChanged<String> onChanged;
  @override
  State<CardMarkupField> createState() => _CardMarkupFieldState();
}

class _CardMarkupFieldState extends State<CardMarkupField> {
  late String value = widget.initial;
  int revision = 0;
  void update(String text) {
    value = text;
    widget.onChanged(text);
  }

  Future<void> expand() async {
    final next = await _expandText(
      context,
      widget.label,
      TextEditingValue(text: value),
      sourceMode: false,
    );
    if (!mounted) return;
    if (next.text != value) update(next.text);
    setState(() => revision++);
  }

  @override
  Widget build(BuildContext c) => DecoratedBox(
    decoration: BoxDecoration(
      color: c.panel,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: c.line),
    ),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 8, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.label,
                  style: TextStyle(color: c.muted, fontWeight: FontWeight.w600),
                ),
              ),
              ToolIcon(
                Icons.open_in_full_rounded,
                c.t(
                  'Развернуть поле «${widget.label}»',
                  'Expand ${widget.label}',
                ),
                widget.enabled ? expand : null,
              ),
            ],
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 200),
            child: SingleChildScrollView(
              primary: false,
              child: _LiveBody(
                key: ValueKey(revision),
                initial: value,
                label: widget.label,
                enabled: widget.enabled,
                onChanged: update,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _LiveBody extends StatefulWidget {
  const _LiveBody({
    super.key,
    required this.initial,
    required this.label,
    required this.enabled,
    required this.onChanged,
  });
  final String initial, label;
  final bool enabled;
  final ValueChanged<String> onChanged;
  @override
  State<_LiveBody> createState() => _LiveBodyState();
}

class _LiveBodyState extends State<_LiveBody> {
  late final pieces = _pieces(widget.initial);
  @override
  Widget build(BuildContext c) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (var i = 0; i < pieces.length; i += 2)
        Padding(
          padding: EdgeInsets.only(top: i == 0 ? 0 : 6),
          child: _MarkupBlock(
            initial: pieces[i],
            label: widget.label,
            enabled: widget.enabled,
            onChanged: (v) {
              pieces[i] = v;
              widget.onChanged(pieces.join());
            },
          ),
        ),
    ],
  );
}

class _MarkupBlock extends StatefulWidget {
  const _MarkupBlock({
    required this.initial,
    required this.label,
    required this.enabled,
    required this.onChanged,
  });
  final String initial, label;
  final bool enabled;
  final ValueChanged<String> onChanged;
  @override
  State<_MarkupBlock> createState() => _MarkupBlockState();
}

class _MarkupBlockState extends State<_MarkupBlock> {
  late final controller = TextEditingController(text: widget.initial);
  final focus = FocusNode();
  bool editing = false;
  late String preview = cardPreviewHtml(widget.initial);
  int? clickOffset;
  final previewKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    focus.addListener(onFocus);
  }

  void onFocus() {
    if (!focus.hasFocus && editing && mounted) {
      setState(() {
        editing = false;
        preview = cardPreviewHtml(controller.text);
      });
    }
  }

  @override
  void dispose() {
    focus.removeListener(onFocus);
    focus.dispose();
    controller.dispose();
    super.dispose();
  }

  int? sourceOffset(Offset global) {
    final hits = BoxHitTestResult();
    final box = previewKey.currentContext?.findRenderObject();
    if (box is! RenderBox) return null;
    box.hitTest(hits, position: box.globalToLocal(global));
    for (final hit in hits.path) {
      final paragraph = hit.target;
      if (paragraph is! RenderParagraph) continue;
      final visible = paragraph.text.toPlainText();
      final at = paragraph
          .getPositionForOffset(paragraph.globalToLocal(global))
          .offset
          .clamp(0, visible.length);
      for (final radius in [24, 8, 3]) {
        final start = (at - radius).clamp(0, at),
            end = (at + radius).clamp(at, visible.length);
        if (end == start) continue;
        final located = controller.text.indexOf(visible.substring(start, end));
        if (located >= 0) return located + at - start;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext c) {
    if (editing && widget.enabled) {
      return TextField(
        controller: controller,
        focusNode: focus,
        autofocus: true,
        minLines: 2,
        maxLines: null,
        decoration: InputDecoration(hintText: widget.label),
        onChanged: widget.onChanged,
      );
    }
    return Semantics(
      label: c.t('Править: ${widget.label}', 'Edit ${widget.label}'),
      button: widget.enabled,
      child: InkWell(
        onTapDown: widget.enabled
            ? (d) => clickOffset = sourceOffset(d.globalPosition)
            : null,
        onTap: widget.enabled
            ? () {
                controller.selection = TextSelection.collapsed(
                  offset:
                      clickOffset ??
                      (controller.selection.isValid
                          ? controller.selection.extentOffset
                          : 0),
                );
                clickOffset = null;
                setState(() => editing = true);
              }
            : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          child: controller.text.trim().isEmpty
              ? Text(
                  c.t('Добавить текст…', 'Add text…'),
                  style: TextStyle(color: c.muted),
                )
              : IgnorePointer(
                  child: HtmlWidget(
                    preview,
                    key: previewKey,
                    textStyle: TextStyle(color: c.ink, height: 1.45),
                    buildAsync: false,
                  ),
                ),
        ),
      ),
    );
  }
}

Future<TextEditingValue> _expandText(
  BuildContext context,
  String label,
  TextEditingValue initial, {
  required bool sourceMode,
  EditableTextContextMenuBuilder? contextMenuBuilder,
  MoveSuggestions? suggestion,
  InlineWriter? writer,
  VoidCallback? dismissSuggestion,
}) async {
  var draft = initial.copyWith(composing: TextRange.empty);
  await showDialog<void>(
    context: context,
    builder: (_) => _FullField(
      label: label,
      initial: initial,
      sourceMode: sourceMode,
      contextMenuBuilder: contextMenuBuilder,
      suggestion: suggestion,
      writer: writer,
      dismissSuggestion: dismissSuggestion,
      onChanged: (v) => draft = v,
    ),
  );
  return draft.copyWith(composing: TextRange.empty);
}

class ExpandTextButton extends StatelessWidget {
  const ExpandTextButton(
    this.label,
    this.controller, {
    super.key,
    this.enabled = true,
    this.onChanged,
    this.contextMenuBuilder,
    this.suggestion,
    this.writer,
    this.dismissSuggestion,
  });
  final String label;
  final TextEditingController controller;
  final MoveSuggestions? suggestion;
  final InlineWriter? writer;
  final VoidCallback? dismissSuggestion;
  final EditableTextContextMenuBuilder? contextMenuBuilder;
  final bool enabled;
  final ValueChanged<String>? onChanged;
  @override
  Widget build(BuildContext c) => ToolIcon(
    Icons.open_in_full_rounded,
    c.t('Развернуть поле «$label»', 'Expand $label'),
    enabled
        ? () async {
            final next = await _expandText(
              c,
              label,
              controller.value,
              sourceMode: true,
              contextMenuBuilder: contextMenuBuilder,
              suggestion: suggestion,
              writer: writer,
              dismissSuggestion: dismissSuggestion,
            );
            if (!c.mounted || writer != null) return;
            final changed = controller.text != next.text;
            controller.value = next;
            if (changed) onChanged?.call(next.text);
          }
        : null,
  );
}

class ExpandableFormField extends StatefulWidget {
  const ExpandableFormField({
    super.key,
    this.fieldKey,
    required this.initial,
    required this.label,
    this.enabled = true,
    this.autofocus = false,
    this.minLines = 3,
    this.maxLines = 10,
    this.onChanged,
    this.validator,
    this.expandLabel,
  });
  final Key? fieldKey;
  final String initial, label;
  final String? expandLabel;
  final bool enabled, autofocus;
  final int minLines, maxLines;
  final ValueChanged<String>? onChanged;
  final FormFieldValidator<String>? validator;
  @override
  State<ExpandableFormField> createState() => _ExpandableFormFieldState();
}

class _ExpandableFormFieldState extends State<ExpandableFormField> {
  late final text = TextEditingController(text: widget.initial);
  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) => TextFormField(
    key: widget.fieldKey,
    controller: text,
    autofocus: widget.autofocus,
    enabled: widget.enabled,
    minLines: widget.minLines,
    maxLines: widget.maxLines,
    onChanged: widget.onChanged,
    validator: widget.validator,
    autovalidateMode: AutovalidateMode.onUserInteractionIfError,
    decoration: InputDecoration(
      labelText: widget.label,
      alignLabelWithHint: true,
      suffixIcon: ExpandTextButton(
        widget.expandLabel ?? widget.label,
        text,
        enabled: widget.enabled,
        onChanged: widget.onChanged,
      ),
    ),
  );
}

class _FullField extends StatefulWidget {
  const _FullField({
    required this.label,
    required this.initial,
    required this.sourceMode,
    this.contextMenuBuilder,
    this.suggestion,
    this.writer,
    this.dismissSuggestion,
    required this.onChanged,
  });
  final String label;
  final TextEditingValue initial;
  final bool sourceMode;
  final MoveSuggestions? suggestion;
  final InlineWriter? writer;
  final VoidCallback? dismissSuggestion;
  final EditableTextContextMenuBuilder? contextMenuBuilder;
  final ValueChanged<TextEditingValue> onChanged;
  @override
  State<_FullField> createState() => _FullFieldState();
}

class _FullFieldState extends State<_FullField> {
  final focus = FocusNode();
  late final text =
      widget.writer?.editor ??
      TextEditingController.fromValue(
        widget.initial.copyWith(composing: TextRange.empty),
      );
  late bool sourceMode = widget.sourceMode;
  @override
  void initState() {
    super.initState();
    text.addListener(report);
    widget.suggestion?.addListener(updateSuggestion);
    widget.writer?.addListener(updateSuggestion);
  }

  void updateSuggestion() {
    if (mounted) setState(() {});
  }

  void report() {
    widget.onChanged(text.value);
    if (text.text.isNotEmpty) widget.dismissSuggestion?.call();
  }

  void acceptSuggestion() {
    if (widget.writer?.active == true) {
      widget.writer!.keep();
      focus.requestFocus();
      return;
    }
    final value = widget.suggestion?.current ?? '';
    if (value.isEmpty || text.text.isNotEmpty) return;
    text.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
    focus.requestFocus();
  }

  @override
  void dispose() {
    text.removeListener(report);
    widget.suggestion?.removeListener(updateSuggestion);
    widget.writer?.removeListener(updateSuggestion);
    focus.dispose();
    if (widget.writer == null) text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) {
    final writing = widget.writer?.active == true;
    final moves = writing ? widget.writer!.moves : widget.suggestion;
    void dismiss() {
      if (writing) {
        widget.writer!.cancel();
      } else {
        widget.dismissSuggestion?.call();
      }
    }

    return Dialog.fullscreen(
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              Navigator.pop(c),
          if (sourceMode && widget.writer != null) ...widget.writer!.shortcuts,
          if (sourceMode && writing)
            const SingleActivator(LogicalKeyboardKey.escape): dismiss,
          if (sourceMode && (writing || text.text.isEmpty) && moves != null)
            ...moves.shortcuts(acceptSuggestion, dismiss),
        },
        child: Scaffold(
          bottomNavigationBar:
              sourceMode &&
                  (writing || text.text.isEmpty) &&
                  (moves?.visible ?? false)
              ? SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                    child: MoveSuggestionBar(
                      moves!,
                      focus: focus,
                      accept: acceptSuggestion,
                    ),
                  ),
                )
              : null,
          appBar: AppBar(
            automaticallyImplyLeading: false,
            title: Text(widget.label, overflow: TextOverflow.ellipsis),
            actions: [
              if (sourceMode && widget.writer != null)
                ToolIcon(
                  Icons.edit_rounded,
                  c.t('Помощник письма (Ctrl+Q)', 'Writing assistant (Ctrl+Q)'),
                  () => widget.writer!.open(),
                ),
              ToolIcon(
                sourceMode ? Icons.visibility_outlined : Icons.code,
                sourceMode
                    ? c.t('Показать оформление', 'Show formatting')
                    : c.t('Редактировать весь исходник', 'Edit entire source'),
                () => setState(() => sourceMode = !sourceMode),
              ),
              ToolIcon(
                Icons.close_fullscreen,
                c.t('Свернуть поле', 'Collapse field'),
                () => Navigator.pop(c),
              ),
              const SizedBox(width: 12),
            ],
          ),
          body: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1120),
                child: sourceMode
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (widget.writer?.panelOpen == true)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: WritingPromptPanel(widget.writer!, focus),
                            ),
                          Expanded(
                            child: TextFormField(
                              controller: text,
                              focusNode: focus,
                              contextMenuBuilder:
                                  widget.contextMenuBuilder ??
                                  (c, e) =>
                                      AdaptiveTextSelectionToolbar.editableText(
                                        editableTextState: e,
                                      ),
                              autofocus: true,
                              expands: true,
                              minLines: null,
                              maxLines: null,
                              textAlignVertical: TextAlignVertical.top,
                              decoration: InputDecoration(
                                labelText: c.t('Исходник', 'Source'),
                                hintText: widget.suggestion?.current,
                                hintMaxLines: 5,
                                hintStyle: TextStyle(
                                  color:
                                      Theme.of(c).brightness == Brightness.dark
                                      ? const Color(0xffa4a4a4)
                                      : const Color(0xff676767),
                                ),
                                alignLabelWithHint: true,
                              ),
                            ),
                          ),
                        ],
                      )
                    : SingleChildScrollView(
                        primary: false,
                        child: _LiveBody(
                          initial: text.text,
                          label: widget.label,
                          enabled: true,
                          onChanged: (value) => text.text = value,
                        ),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class WritingPromptPanel extends StatefulWidget {
  const WritingPromptPanel(this.writer, this.returnFocus, {super.key});
  final InlineWriter writer;
  final FocusNode returnFocus;
  @override
  State<WritingPromptPanel> createState() => _WritingPromptPanelState();
}

class _WritingPromptPanelState extends State<WritingPromptPanel> {
  final promptFocus = FocusNode();
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          ModalRoute.of(context)?.isCurrent == true &&
          !widget.writer.moves.loading) {
        promptFocus.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    promptFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) {
    final writer = widget.writer, returnFocus = widget.returnFocus;
    final label = writer.moves.count > 0
        ? c.t('Уточнение', 'Refinement')
        : c.t('Задание', 'Request');
    void submit() {
      if (!writer.canSubmit) return;
      returnFocus.requestFocus();
      writer.generate();
    }

    void cancel() {
      writer.cancel();
      returnFocus.requestFocus();
    }

    return Align(
      alignment: Alignment.centerRight,
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 390),
        child: Material(
          key: const ValueKey('writing-prompt'),
          color: c.raised,
          elevation: 4,
          shadowColor: Colors.black26,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: c.line),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CallbackShortcuts(
                  bindings: {
                    const SingleActivator(LogicalKeyboardKey.escape): cancel,
                    const SingleActivator(LogicalKeyboardKey.enter): submit,
                  },
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: writer.instruction,
                          focusNode: promptFocus,
                          minLines: 1,
                          maxLines: 2,
                          readOnly: writer.moves.loading,
                          textInputAction: TextInputAction.done,
                          onSubmitted: (_) => submit(),
                          decoration: InputDecoration(
                            labelText: label,
                            isDense: true,
                            suffixIcon: ExpandTextButton(
                              label,
                              writer.instruction,
                              enabled: !writer.moves.loading,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      ValueListenableBuilder<TextEditingValue>(
                        valueListenable: writer.instruction,
                        builder: (_, _, _) => IconButton.filledTonal(
                          tooltip: c.t(
                            'Отправить задание',
                            'Submit writing request',
                          ),
                          onPressed: writer.canSubmit ? submit : null,
                          icon: const Icon(Icons.check_rounded, size: 20),
                        ),
                      ),
                      ToolIcon(
                        Icons.close_rounded,
                        c.t('Отменить правку', 'Discard writing changes'),
                        cancel,
                      ),
                    ],
                  ),
                ),
                if (writer.error.isNotEmpty || writer.repeated)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      writer.repeated
                          ? c.t(
                              'Модель повторила вариант. Попробуйте уточнить задание.',
                              'The model repeated a variant. Try refining the request.',
                            )
                          : writer.error,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: c.muted, fontSize: 12),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
