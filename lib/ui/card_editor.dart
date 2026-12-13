import 'dart:convert';
import 'package:flutter/material.dart';
import '../core/models.dart';
import '../core/assistant_tasks.dart';
import 'design.dart';
import 'text_editor.dart';

class CardEditor extends StatefulWidget {
  const CardEditor({
    super.key,
    required this.data,
    required this.title,
    required this.editing,
    required this.ask,
    this.onDelete,
  });
  final Json data;
  final String title;
  final bool editing;
  final AskModel ask;
  final Future<bool> Function()? onDelete;
  @override
  State<CardEditor> createState() => _CardEditorState();
}

class _CardEditorState extends State<CardEditor> {
  late Json draft = Json.from(jsonDecode(jsonEncode(widget.data)));
  late String title = widget.title;
  final form = GlobalKey<FormState>();
  int revision = 0;
  bool working = false;
  String note = '';
  Json? original;
  Future<void> translate() async {
    setState(() {
      working = true;
      note = '';
    });
    try {
      final previous = draft;
      final translated = await translateCard(
        draft,
        (m) {
          if (!mounted) throw StateError('Closed');
          return widget.ask(m);
        },
        progress: (n, total) {
          if (mounted) setState(() => note = '$n / $total');
        },
      );
      if (mounted) {
        setState(() {
          original = previous;
          draft = translated;
          revision++;
          note = context.t(
            'Перевод готов. Проверьте текст и сохраните карточку.',
            'Translation ready. Review it and save the card.',
          );
        });
      }
    } catch (e) {
      if (mounted) setState(() => note = e.toString());
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  @override
  Widget build(BuildContext c) => Sheet(
    widget.editing
        ? c.t('Карточка персонажа', 'Character card')
        : c.t('Новое приключение', 'New adventure'),
    Form(
      key: form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: working ? null : translate,
                icon: const Icon(Icons.translate, size: 17),
                label: Text(
                  c.t('Перевести на русский', 'Translate into Russian'),
                ),
              ),
              if (original != null)
                TextButton(
                  onPressed: working
                      ? null
                      : () => setState(() {
                          draft = original!;
                          original = null;
                          revision++;
                          note = '';
                        }),
                  child: Text(c.t('Отменить перевод', 'Undo translation')),
                ),
            ],
          ),
          if (working) const LinearProgressIndicator(),
          if (note.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: SelectableText(note),
            ),
          const SizedBox(height: 8),
          TextFormField(
            initialValue: title,
            enabled: !working,
            autofocus: true,
            decoration: InputDecoration(
              labelText: c.t('Название приключения', 'Adventure title'),
            ),
            validator: (v) => (v ?? '').trim().isEmpty
                ? c.t('Введите название', 'Enter a title')
                : null,
            onChanged: (v) => title = v.trim(),
          ),
          for (final e in {
            'name': c.t('Имя персонажа', 'Character name'),
            'description': c.t('Описание', 'Description'),
            'personality': c.t('Характер', 'Personality'),
            'scenario': c.t('Сценарий', 'Scenario'),
            'first_mes': c.t('Первое сообщение', 'First message'),
            'mes_example': c.t('Примеры диалогов', 'Dialogue examples'),
            'system_prompt': c.t(
              'Инструкции персонажа',
              'Character instructions',
            ),
            'post_history_instructions': c.t(
              'Инструкции после истории',
              'Post-history instructions',
            ),
          }.entries)
            if ([
                  'name',
                  'description',
                  'personality',
                  'scenario',
                  'first_mes',
                ].contains(e.key) ||
                str(draft[e.key]).isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: e.key != 'name'
                    ? CardMarkupField(
                        key: ValueKey('${e.key}:$revision'),
                        label: e.value,
                        initial: str(draft[e.key]),
                        enabled: !working,
                        onChanged: (v) => draft[e.key] = v,
                      )
                    : TextFormField(
                        key: ValueKey('${e.key}:$revision'),
                        initialValue: str(draft[e.key]),
                        enabled: !working,
                        decoration: InputDecoration(labelText: e.value),
                        onChanged: (v) => draft[e.key] = v,
                        validator: (v) => (v ?? '').trim().isEmpty
                            ? c.t('Введите имя', 'Enter a name')
                            : null,
                      ),
              ),
        ],
      ),
    ),
    width: 1000,
    actions: [
      if (widget.onDelete != null)
        ToolIcon(
          Icons.delete_outline,
          c.t(
            'Удалить персонажа и приключение',
            'Delete character and adventure',
          ),
          working
              ? null
              : () async {
                  try {
                    final removed = await widget.onDelete!();
                    if (removed && c.mounted) Navigator.pop(c);
                  } catch (e) {
                    if (c.mounted) {
                      setState(() => note = '${c.t('Ошибка', 'Error')} · $e');
                    }
                  }
                },
        ),
      TextButton(
        onPressed: () => Navigator.pop(c),
        child: Text(c.t('Отмена', 'Cancel')),
      ),
      FilledButton(
        onPressed: working
            ? null
            : () {
                if (form.currentState!.validate()) {
                  Navigator.pop(c, (title, draft));
                }
              },
        child: Text(
          widget.editing ? c.t('Сохранить', 'Save') : c.t('Создать', 'Create'),
        ),
      ),
    ],
  );
}
