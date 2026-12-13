import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'design.dart';

/// Draft alternatives for the current reply. Shared by both composer sizes.
class MoveSuggestions extends ChangeNotifier {
  MoveSuggestions(this._request);
  final VoidCallback _request;
  final _options = <String>[];
  int _index = 0;
  bool _selectNew = true;
  bool visible = false, loading = false;
  String notice = '';
  void showNotice(String message) {
    notice = message;
    notifyListeners();
  }

  String get current => _options.isEmpty ? '' : _options[_index];
  int get count => _options.length;
  int get position => _index + 1;
  Iterable<String> get recent => _options.reversed.take(4);
  bool get hasPrevious => _index > 0;
  bool get hasNext => _index + 1 < count;

  void generate() {
    if (visible && !loading) _request();
  }

  void move(int delta) {
    final next = _index + delta;
    if (next < 0 || next >= count) return;
    _index = next;
    _selectNew = false;
    notifyListeners();
  }

  void begin() {
    notice = '';
    visible = loading = _selectNew = true;
    notifyListeners();
  }

  bool finish([String? result]) =>
      finishBatch(result == null ? const [] : [result]);

  bool finishBatch(Iterable<String> results) {
    loading = false;
    String normalize(String s) =>
        s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    final firstNew = count;
    final seen = _options.map(normalize).toSet();
    for (final result in results) {
      if (result.trim().isNotEmpty && seen.add(normalize(result))) {
        _options.add(result);
      }
    }
    final unique = count > firstNew;
    if (unique && _selectNew) _index = firstNew;
    notifyListeners();
    return unique;
  }

  void clear() {
    if (!visible) return;
    visible = loading = false;
    _options.clear();
    _index = 0;
    notice = '';
    notifyListeners();
  }

  Map<ShortcutActivator, VoidCallback> shortcuts(
    VoidCallback accept,
    VoidCallback dismiss,
  ) => {
    if (visible) const SingleActivator(LogicalKeyboardKey.escape): dismiss,
    if (visible && !loading)
      const SingleActivator(LogicalKeyboardKey.keyR, alt: true): generate,
    if (count > 0) const SingleActivator(LogicalKeyboardKey.tab): accept,
    if (hasPrevious)
      const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true): () =>
          move(-1),
    if (hasNext)
      const SingleActivator(LogicalKeyboardKey.arrowRight, alt: true): () =>
          move(1),
  };
}

class MoveSuggestionBar extends StatelessWidget {
  const MoveSuggestionBar(
    this.moves, {
    super.key,
    required this.focus,
    required this.accept,
  });
  final MoveSuggestions moves;
  final FocusNode focus;
  final VoidCallback accept;

  @override
  Widget build(BuildContext c) {
    Widget button(
      IconData icon,
      String label,
      VoidCallback? action, {
      bool loading = false,
    }) => IconButton(
      style: IconButton.styleFrom(
        minimumSize: const Size(32, 32),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      tooltip: label,
      icon: loading
          ? const SizedBox.square(
              dimension: 15,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(icon, size: 17),
      onPressed: action == null
          ? null
          : () {
              focus.requestFocus();
              action();
            },
    );
    return Align(
      alignment: Alignment.centerRight,
      heightFactor: 1,
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (moves.notice.isNotEmpty)
            Tooltip(
              message: moves.notice,
              child: Semantics(
                liveRegion: true,
                label: moves.notice,
                child: Icon(Icons.info_outline, size: 16, color: c.muted),
              ),
            ),
          if (moves.count > 0) ...[
            button(
              Icons.chevron_left,
              c.t('Предыдущий вариант', 'Previous suggestion'),
              moves.hasPrevious ? () => moves.move(-1) : null,
            ),
            Semantics(
              label: c.t(
                'Вариант ${moves.position} из ${moves.count}',
                'Suggestion ${moves.position} of ${moves.count}',
              ),
              excludeSemantics: true,
              child: Text(
                '${moves.position} / ${moves.count}',
                style: TextStyle(color: c.muted, fontSize: 12),
              ),
            ),
            button(
              Icons.chevron_right,
              c.t('Следующий вариант', 'Next suggestion'),
              moves.hasNext ? () => moves.move(1) : null,
            ),
          ],
          button(
            Icons.refresh_rounded,
            c.t('Предложить другой ход', 'Generate another move'),
            moves.loading ? null : moves.generate,
            loading: moves.loading,
          ),
          if (moves.count > 0)
            TextButton(
              onPressed: accept,
              child: Text(c.t('Tab · принять', 'Tab · accept')),
            ),
        ],
      ),
    );
  }
}
