import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/api.dart';
import '../core/assistant_tasks.dart';
import 'move_suggestions.dart';

/// Keeps the insertion range anchored to the user's original draft as variants change.
class InlineWriter extends ChangeNotifier {
  InlineWriter(this.editor, this.onOpen, this.complete) {
    editor.addListener(_edited);
    moves.addListener(_showVariant);
  }
  final TextEditingController editor;
  final VoidCallback onOpen;
  final Future<List<String>> Function(Api api, String task, String draft)
  complete;
  final instruction = TextEditingController();
  late final moves = MoveSuggestions(generate);
  TextEditingValue? _base;
  TextRange _range = TextRange.empty;
  String _displayed = '', _brief = '', error = '';
  Api? _request;
  bool panelOpen = false, rewrite = false, repeated = false;
  bool get active => _base != null;
  bool get canSubmit =>
      _request == null &&
      (rewrite || instruction.text.trim().isNotEmpty || moves.count > 0);

  Map<ShortcutActivator, VoidCallback> get shortcuts => {
    const SingleActivator(
      LogicalKeyboardKey.keyQ,
      control: true,
      includeRepeats: false,
    ): openFromKeyboard,
    // Some Windows layouts report the Cyrillic Й key by its Unicode value.
    const SingleActivator(
      LogicalKeyboardKey(0x0439),
      control: true,
      includeRepeats: false,
    ): openFromKeyboard,
  };

  void openFromKeyboard() {
    final selected = editor.selection;
    open(
      selection:
          (selected.isCollapsed || !selected.isValid) && editor.text.isNotEmpty
          ? TextSelection(baseOffset: 0, extentOffset: editor.text.length)
          : selected,
    );
  }

  void open({TextSelection? selection, bool? replace}) {
    onOpen();
    if (!active || replace != null) {
      keep();
      _base = editor.value;
      final selected = selection ?? editor.selection;
      final valid = selected.isValid && selected.end <= editor.text.length;
      final caret = valid ? selected.extentOffset : editor.text.length;
      rewrite = valid && !selected.isCollapsed && (replace ?? true);
      _range = rewrite
          ? TextRange(start: selected.start, end: selected.end)
          : TextRange.collapsed(caret);
      _displayed = editor.text;
    } else if (moves.count > 0 && !panelOpen) {
      instruction.clear();
    }
    panelOpen = true;
    notifyListeners();
  }

  void _edited() {
    if (active && editor.text != _displayed) keep();
  }

  void _showVariant() {
    final base = _base;
    if (base != null && moves.count > 0) {
      final option = moves.current;
      final next = base.text.replaceRange(_range.start, _range.end, option);
      if (_displayed != next) {
        _displayed = next;
        editor.value = TextEditingValue(
          text: next,
          selection: TextSelection.collapsed(
            offset: _range.start + option.length,
          ),
        );
      }
    }
    notifyListeners();
  }

  Future<void> generate() async {
    final base = _base;
    if (base == null || !canSubmit) return;
    final api = Api();
    _request = api;
    error = '';
    repeated = false;
    final input = instruction.text.trim();
    final refining = panelOpen && moves.count > 0;
    final brief = [
      _brief,
      if (panelOpen && input.isNotEmpty && input != _brief) input,
    ].where((s) => s.isNotEmpty).join('\n');
    final task = playerWritingTask(
      before: _range.textBefore(base.text),
      selection: _range.textInside(base.text),
      after: _range.textAfter(base.text),
      instruction: brief,
      rewrite: rewrite,
      previous: refining ? moves.current : '',
    );
    final prompt = [
      task,
      if (moves.count > 0) ...[
        'Offer a new alternative. These previous suggestions are unplayed:',
        ...moves.recent,
      ],
    ].join('\n');
    moves.begin();
    try {
      final options = await complete(api, prompt, '${base.text}\n$brief');
      if (_request != api) return;
      _brief = brief;
      panelOpen = false;
      final original = _range.textInside(base.text).trim();
      final variants = rewrite
          ? options.where((option) => option.trim() != original)
          : options;
      if (!moves.finishBatch(variants)) {
        repeated = panelOpen = true;
        notifyListeners();
      }
    } catch (e) {
      if (_request == api) {
        error = e.toString();
        panelOpen = true;
        moves.finish();
      }
    } finally {
      if (_request == api) {
        _request = null;
        notifyListeners();
      }
      api.close();
    }
  }

  void keep() {
    if (!active) return;
    _base = null;
    panelOpen = repeated = false;
    _request?.close();
    _request = null;
    error = '';
    instruction.clear();
    _brief = '';
    moves.clear();
    notifyListeners();
  }

  void cancel() {
    final base = _base;
    if (base == null) return;
    keep();
    editor.value = base;
  }

  @override
  void dispose() {
    _request?.close();
    _request = null;
    editor.removeListener(_edited);
    moves.dispose();
    instruction.dispose();
    super.dispose();
  }
}
