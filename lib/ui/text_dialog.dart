import 'package:flutter/material.dart';
import 'design.dart';
import 'text_editor.dart';

Future<String?> askText(
  BuildContext context,
  String title,
  String label, {
  String initial = '',
  String? submitLabel,
  int lines = 1,
  bool allowEmpty = false,
  Widget? belowField,
  String? Function(String value)? validate,
}) async {
  final field = GlobalKey<FormFieldState<String>>();
  String? check(String? value) => !allowEmpty && (value ?? '').trim().isEmpty
      ? context.t('Заполните это поле', 'Enter a value')
      : validate?.call((value ?? '').trim());
  void submit(BuildContext c) {
    final state = field.currentState!;
    final value = state.value ?? '';
    if (state.validate()) {
      Navigator.pop(
        c,
        lines > 1 && value.trim().isNotEmpty ? value : value.trim(),
      );
    }
  }

  return showDialog<String>(
    context: context,
    builder: (c) => Sheet(
      title,
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (lines > 1)
            ExpandableFormField(
              fieldKey: field,
              initial: initial,
              label: label,
              expandLabel: title,
              autofocus: true,
              minLines: lines,
              maxLines: 12,
              validator: check,
            )
          else
            TextFormField(
              key: field,
              initialValue: initial,
              autofocus: true,
              validator: check,
              autovalidateMode: AutovalidateMode.onUserInteractionIfError,
              onEditingComplete: () {},
              onFieldSubmitted: (_) => submit(c),
              decoration: InputDecoration(labelText: label),
            ),
          if (belowField != null) ...[const SizedBox(height: 16), belowField],
        ],
      ),
      width: lines > 1 ? 1000 : 540,
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: Text(c.t('Отмена', 'Cancel')),
        ),
        FilledButton(
          onPressed: () => submit(c),
          child: Text(submitLabel ?? c.t('Сохранить', 'Save')),
        ),
      ],
    ),
  );
}
