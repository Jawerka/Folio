import 'package:flutter/material.dart';
import '../core/models.dart';
import '../core/store.dart';
import 'design.dart';
import 'text_editor.dart';

class PersonaPicker extends StatefulWidget {
  const PersonaPicker(this.lib, {super.key, this.story});
  final Library lib;
  final Story? story;
  @override
  State<PersonaPicker> createState() => _PersonaPickerState();
}

class _PersonaPickerState extends State<PersonaPicker> {
  PersonaBook get book => widget.lib.personas;
  bool showArchive = false;
  String error = '';

  void save(List<PlayerPersona> profiles, String defaultId) {
    try {
      widget.lib.savePersonas(
        PersonaBook(profiles, book.originalId, defaultId),
      );
      setState(() => error = '');
    } catch (e) {
      setState(() => error = e.toString());
    }
  }

  void put(PlayerPersona next) {
    final list = [...book.profiles];
    final index = list.indexWhere((p) => p.id == next.id);
    if (index < 0) {
      list.add(next);
    } else {
      list[index] = next;
    }
    save(list, book.defaultId);
  }

  Future<void> edit([PlayerPersona? profile]) async {
    var name = profile?.name ?? '', bio = profile?.bio ?? '';
    final form = GlobalKey<FormState>();
    final next = await showDialog<PlayerPersona>(
      context: context,
      builder: (c) => Sheet(
        profile == null
            ? c.t('Новый герой', 'New player character')
            : c.t('Редактировать героя', 'Edit player character'),
        Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                autofocus: true,
                initialValue: name,
                decoration: InputDecoration(
                  labelText: c.t('Имя героя', 'Character name'),
                ),
                validator: (v) => (v ?? '').trim().isEmpty
                    ? c.t('Введите имя', 'Enter a name')
                    : null,
                onChanged: (v) => name = v.trim(),
              ),
              const SizedBox(height: 16),
              CardMarkupField(
                initial: bio,
                label: c.t('Квента', 'Backstory'),
                onChanged: (v) => bio = v,
              ),
            ],
          ),
        ),
        width: 900,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: Text(c.t('Отмена', 'Cancel')),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) {
                Navigator.pop(
                  c,
                  PlayerPersona(
                    profile?.id ?? newId(),
                    name,
                    bio,
                    archived: profile?.archived ?? false,
                  ),
                );
              }
            },
            child: Text(c.t('Сохранить', 'Save')),
          ),
        ],
      ),
    );
    if (next != null && mounted) put(next);
  }

  @override
  Widget build(BuildContext c) {
    final story = widget.story;
    final pinned = story == null ? null : widget.lib.playerFor(story);
    final profiles = [
      if (pinned != null && book.lookup(pinned.id) == null) pinned,
      ...book.profiles,
    ];
    return Sheet(
      c.t('Герои игрока', 'Player characters'),
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            story == null
                ? c.t(
                    'Эти герои доступны во всех приключениях. Звезда отмечает героя для новых чатов.',
                    'These characters are available in every adventure. The star marks the default for new chats.',
                  )
                : c.t(
                    'Выберите, за кого играть в этой истории. Звезда задаёт героя для новых чатов.',
                    'Choose who you play in this story. The star sets the default for new chats.',
                  ),
            style: TextStyle(color: c.muted),
          ),
          const SizedBox(height: 12),
          for (final p in profiles.where(
            (p) => !p.archived || showArchive || p.id == pinned?.id,
          )) ...[
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 8),
              title: Text(p.name, maxLines: 2, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                [
                  if (p.id == pinned?.id)
                    c.t('В этой истории', 'Playing in this story'),
                  if (p.archived) c.t('В архиве', 'Archived'),
                  if (p.bio.isNotEmpty) p.bio,
                ].join(' · '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              leading: ToolIcon(
                p.id == book.defaultId
                    ? Icons.star_rounded
                    : Icons.star_border_rounded,
                p.id == book.defaultId
                    ? c.t('По умолчанию', 'Default for new chats')
                    : c.t('Для новых чатов: ${p.name}', 'Default to ${p.name}'),
                p.archived ||
                        book.lookup(p.id) == null ||
                        p.id == book.defaultId
                    ? null
                    : () => save(book.profiles, p.id),
                color: c.accent,
              ),
              onTap: story == null
                  ? () => edit(p)
                  : p.archived && p.id != pinned?.id
                  ? null
                  : () => Navigator.pop(c, p),
              trailing: PopupMenuButton<String>(
                tooltip: c.t('Действия с героем ${p.name}', 'Manage ${p.name}'),
                onSelected: (choice) {
                  if (choice == 'edit') {
                    edit(p);
                  } else {
                    put(
                      PlayerPersona(p.id, p.name, p.bio, archived: !p.archived),
                    );
                  }
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 'edit',
                    child: Text(
                      c.t('Редактировать героя', 'Edit player character'),
                    ),
                  ),
                  if (p.id != book.defaultId && book.lookup(p.id) != null)
                    PopupMenuItem(
                      value: 'archive',
                      child: Text(
                        p.archived
                            ? c.t('Вернуть из архива', 'Restore from archive')
                            : c.t('В архив', 'Archive'),
                      ),
                    ),
                ],
              ),
            ),
            Divider(height: 1, color: c.line),
          ],
          if (book.profiles.any((p) => p.archived))
            TextButton(
              onPressed: () => setState(() => showArchive = !showArchive),
              child: Text(
                showArchive
                    ? c.t('Скрыть архив', 'Hide archive')
                    : c.t('Показать архив', 'Show archive'),
              ),
            ),
          if (error.isNotEmpty)
            Text(error, style: TextStyle(color: Theme.of(c).colorScheme.error)),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: Text(c.t('Закрыть', 'Close')),
        ),
        FilledButton.icon(
          onPressed: () => edit(),
          icon: const Icon(Icons.person_add_alt_1, size: 18),
          label: Text(c.t('Новый герой', 'New player character')),
        ),
      ],
    );
  }
}
