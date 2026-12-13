import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../core/api.dart';
import '../core/models.dart';
import '../core/model_catalog.dart';
import 'design.dart';

const vault = FlutterSecureStorage();
String keyName(String provider) => 'folio.api.$provider';
String contextDescription(BuildContext c, Connection conn) {
  final source = !conn.autoContext
      ? c.t('Ручной бюджет', 'Manual budget')
      : conn.serviceLimit != null
      ? c.t('По данным сервера', 'Reported by server')
      : conn.referenceLimit != null
      ? c.t('Справочник моделей', 'Model specification')
      : c.t('Резервный бюджет', 'Fallback budget');
  return '${conn.contextLimit} ${c.t('токенов', 'tokens')} · $source';
}

String providerLabel(BuildContext c, String id) => switch (id) {
  'openai' => 'OpenAI',
  'deepseek' => 'DeepSeek',
  _ => c.t('Локальная LLM', 'Local LLM'),
};

class SettingsPanel extends StatefulWidget {
  const SettingsPanel(
    this.source, {
    super.key,
    this.connectionFirst = false,
    this.folder,
    this.changeFolder,
    this.managePlayers,
  });
  final Preferences source;
  final bool connectionFirst;
  final String Function()? folder;
  final Future<void> Function()? changeFolder;
  final Future<void> Function()? managePlayers;
  @override
  State<SettingsPanel> createState() => _SettingsPanelState();
}

class _SettingsPanelState extends State<SettingsPanel> {
  late final s = Preferences.from(widget.source.toJson());
  late bool network = widget.connectionFirst;
  final keyCtrl = TextEditingController(),
      url = TextEditingController(),
      model = TextEditingController(),
      budget = TextEditingController();
  final keys = <String, String>{};
  String note = '';
  String saveError = '';
  ModelCatalog? listing;
  bool working = false, keyReady = false;
  int revision = 0, request = 0;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final rev = ++revision, id = s.provider;
    keyReady = false;
    request++;
    listing = null;
    note = '';
    working = false;
    url.text = s.connection.url;
    model.text = s.connection.model;
    budget.text = s.connection.manualLimit.toString();
    keyCtrl.clear();
    try {
      final key = keys[id] ?? await vault.read(key: keyName(id)) ?? '';
      if (mounted && rev == revision) {
        setState(() {
          keyCtrl.text = key;
          keyReady = true;
        });
        if (network && (id == 'local' || key.isNotEmpty)) await discover();
      }
    } catch (e) {
      if (mounted && rev == revision) {
        setState(() {
          note = e.toString();
          keyReady = true;
        });
      }
    }
  }

  @override
  void dispose() {
    keyCtrl.dispose();
    url.dispose();
    model.dispose();
    budget.dispose();
    super.dispose();
  }

  void capture() {
    s.connection.url = url.text.trim();
    s.connection.model = model.text.trim();
    final n = int.tryParse(budget.text.trim());
    if (n != null && n > 0) s.connection.manualLimit = n;
  }

  void editedEndpoint() {
    capture();
    setState(() {
      request++;
      listing = null;
      note = '';
      working = false;
    });
  }

  Future<void> discover() async {
    final id = ++request;
    capture();
    final snapshot = Preferences.from(s.toJson());
    setState(() {
      working = true;
      note = '';
    });
    final api = Api();
    try {
      final found = await api.catalog(snapshot, keyCtrl.text.trim());
      if (mounted && id == request) {
        found.apply(s.connection);
        setState(() {
          listing = found;
          model.text = s.connection.model;
          note =
              '${context.t('Доступно моделей', 'Available models')} · ${found.models.length}';
        });
      }
    } catch (e) {
      if (mounted && id == request) setState(() => note = e.toString());
    } finally {
      api.close();
      if (mounted && id == request) setState(() => working = false);
    }
  }

  Future<void> save() async {
    capture();
    setState(() => saveError = '');
    try {
      for (final entry in s.connections.entries) {
        final conn = entry.value;
        final provider = providerLabel(context, entry.key);
        try {
          serviceUri(conn.url, 'models');
        } on FormatException catch (e) {
          throw FormatException('$provider · API URL · ${e.message}');
        }
        if (!conn.autoModel && conn.model.isEmpty) {
          throw FormatException(
            '$provider · ${context.t('Укажите модель', 'Enter a model name')}',
          );
        }
      }
      if (!s.connection.autoContext &&
          (int.tryParse(budget.text.trim()) ?? 0) < 1) {
        throw FormatException(
          context.t(
            'Укажите положительный бюджет',
            'Enter a positive token budget',
          ),
        );
      }
      serviceUri(s.sdUrl, 'sdapi/v1/txt2img');
      for (final e in keys.entries) {
        if (e.value.trim().isEmpty) {
          await vault.delete(key: keyName(e.key));
        } else {
          await vault.write(key: keyName(e.key), value: e.value.trim());
        }
      }
      if (mounted) Navigator.pop(context, s);
    } catch (e) {
      if (mounted) {
        setState(
          () => saveError = e is FormatException ? e.message : e.toString(),
        );
      }
    }
  }

  @override
  Widget build(BuildContext c) {
    Widget gap() => const SizedBox(height: 16);
    return Sheet(
      c.t('Настройки', 'Settings'),
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          SegmentedButton<bool>(
            segments: [
              ButtonSegment(
                value: false,
                icon: const Icon(Icons.palette_outlined),
                label: Text(c.t('Оформление', 'Appearance')),
              ),
              ButtonSegment(
                value: true,
                icon: const Icon(Icons.cable),
                label: Text(c.t('Подключения', 'Connections')),
              ),
            ],
            selected: {network},
            onSelectionChanged: (v) {
              setState(() => network = v.first);
              if (network &&
                  keyReady &&
                  (s.provider == 'local' || keyCtrl.text.trim().isNotEmpty)) {
                discover();
              }
            },
          ),
          const SizedBox(height: 24),
          if (network) ...[
            DropdownButtonFormField<String>(
              initialValue: s.provider,
              decoration: InputDecoration(
                labelText: c.t('Провайдер', 'Provider'),
              ),
              items: s.connections.keys
                  .map(
                    (id) => DropdownMenuItem(
                      value: id,
                      child: Text(providerLabel(c, id)),
                    ),
                  )
                  .toList(),
              onChanged: (id) {
                if (id != null) {
                  capture();
                  setState(() => s.provider = id);
                  load();
                }
              },
            ),
            gap(),
            TextField(
              controller: url,
              onChanged: (_) => editedEndpoint(),
              decoration: const InputDecoration(labelText: 'API URL'),
            ),
            gap(),
            TextField(
              enabled: keyReady,
              controller: keyCtrl,
              obscureText: true,
              onChanged: (value) {
                keys[s.provider] = value;
                editedEndpoint();
              },
              decoration: InputDecoration(
                labelText: c.t('Ключ API', 'API key'),
              ),
            ),
            gap(),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                c.t('Автовыбор модели', 'Select model automatically'),
              ),
              subtitle: s.connection.autoModel
                  ? Text(
                      s.connection.confirmed
                          ? s.connection.model
                          : c.t(
                              'Определяется при подключении',
                              'Detected on connection',
                            ),
                    )
                  : null,
              value: s.connection.autoModel,
              onChanged: (on) {
                setState(() => s.connection.autoModel = on);
                if (on && keyReady) discover();
              },
            ),
            if (!s.connection.autoModel)
              TextField(
                controller: model,
                onChanged: (v) => setState(() {
                  s.connection.model = v.trim();
                  listing?.apply(s.connection);
                }),
                decoration: InputDecoration(
                  labelText: c.t('Модель', 'Model'),
                  suffixIcon: listing == null || listing!.models.isEmpty
                      ? null
                      : PopupMenuButton<String>(
                          tooltip: c.t('Выбрать модель', 'Select model'),
                          onSelected: (v) => setState(() {
                            model.text = s.connection.model = v;
                            listing?.apply(s.connection);
                          }),
                          itemBuilder: (_) => listing!.models
                              .map(
                                (m) => PopupMenuItem(
                                  value: m.id,
                                  child: Text(m.id),
                                ),
                              )
                              .toList(),
                        ),
                ),
              ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                c.t(
                  'Автоопределение контекста',
                  'Detect context window automatically',
                ),
              ),
              subtitle: Text(contextDescription(c, s.connection)),
              value: s.connection.autoContext,
              onChanged: (on) => setState(() => s.connection.autoContext = on),
            ),
            if (!s.connection.autoContext)
              TextField(
                controller: budget,
                keyboardType: TextInputType.number,
                onChanged: (_) => setState(capture),
                decoration: InputDecoration(
                  labelText: c.t(
                    'Бюджет контекста в токенах',
                    'Context budget in tokens',
                  ),
                ),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: working || !keyReady ? null : discover,
                icon: const Icon(Icons.sync, size: 16),
                label: Text(
                  working
                      ? c.t('Подключение…', 'Connecting…')
                      : c.t('Обновить с сервера', 'Refresh from server'),
                ),
              ),
            ),
            if (s.provider == 'local')
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(c.t('Передавать видео целиком', 'Send full video')),
                subtitle: Text(
                  c.t(
                    'В выключенном режиме отправляются кадры через FFmpeg.',
                    'When disabled, FFmpeg extracts frames.',
                  ),
                ),
                value: s.nativeVideo,
                onChanged: (v) => setState(() => s.nativeVideo = v),
              ),
            gap(),
            TextFormField(
              initialValue: s.sdUrl,
              decoration: InputDecoration(
                labelText: c.t(
                  'Сервер изображений · Forge / WebUI',
                  'Image server · Forge / WebUI',
                ),
              ),
              onChanged: (v) => s.sdUrl = v.trim(),
            ),
          ] else ...[
            if (widget.folder != null)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.folder_open_outlined),
                title: Text(c.t('Папка приключений', 'Adventures folder')),
                subtitle: Tooltip(
                  message: widget.folder!(),
                  child: Text(
                    widget.folder!(),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                trailing: const Icon(Icons.drive_file_move_outline),
                onTap: working || widget.changeFolder == null
                    ? null
                    : () async {
                        setState(() => working = true);
                        try {
                          await widget.changeFolder!();
                        } finally {
                          if (mounted) setState(() => working = false);
                        }
                      },
              ),
            DropdownButtonFormField(
              initialValue: s.language,
              decoration: InputDecoration(
                labelText: c.t('Язык интерфейса', 'Interface language'),
              ),
              items: const [
                DropdownMenuItem(value: 'ru', child: Text('Русский')),
                DropdownMenuItem(value: 'en', child: Text('English')),
              ],
              onChanged: (v) => setState(() => s.language = v!),
            ),
            gap(),
            DropdownButtonFormField(
              initialValue: s.theme,
              decoration: InputDecoration(labelText: c.t('Тема', 'Theme')),
              items: [
                for (final v in ['dark', 'light', 'system'])
                  DropdownMenuItem(
                    value: v,
                    child: Text(switch (v) {
                      'dark' => c.t('Тёмная', 'Dark'),
                      'light' => c.t('Светлая', 'Light'),
                      _ => c.t('Системная', 'System'),
                    }),
                  ),
              ],
              onChanged: (v) => setState(() => s.theme = v!),
            ),
            gap(),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.people_outline),
              title: Text(c.t('Герои игрока', 'Player characters')),
              subtitle: Text(
                c.t(
                  'Имена и квенты для всех приключений',
                  'Names and backstories for every adventure',
                ),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: widget.managePlayers,
            ),
            gap(),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(c.t('Помощник письма', 'Writing assistant')),
              subtitle: Text(
                c.t(
                  'Ctrl+Q в поле сообщения. Выделите текст, чтобы переписать его.',
                  'Press Ctrl+Q in the message field. Select text to rewrite it.',
                ),
              ),
              value: s.writingTools,
              onChanged: (v) => setState(() => s.writingTools = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(c.t('Автопредложения', 'Automatic suggestions')),
              subtitle: Text(
                c.t(
                  'Предлагать ход от лица героя после ответа. Tab принимает текст.',
                  'Suggest a player move after each reply. Press Tab to accept.',
                ),
              ),
              value: s.autoSuggest,
              onChanged: (v) => setState(() => s.autoSuggest = v),
            ),
            gap(),
            Text(
              '${c.t('Размер текста чата', 'Chat text size')}   ${s.font.round()} px',
            ),
            Slider(
              value: s.font,
              min: 13,
              max: 24,
              divisions: 11,
              onChanged: (v) => setState(() => s.font = v),
            ),
            Text(
              c.t(
                'На полях карты проступила новая звезда.',
                'A new star appeared in the margin of the map.',
              ),
              style: TextStyle(
                fontFamily: 'Spectral',
                fontSize: s.font,
                fontStyle: FontStyle.italic,
              ),
            ),
          ],
          if (network && note.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: SelectableText(note, style: TextStyle(color: c.accent)),
            ),
        ],
      ),
      actions: [
        if (saveError.isNotEmpty)
          Semantics(
            liveRegion: true,
            child: Text(
              saveError,
              style: TextStyle(color: Theme.of(c).colorScheme.error),
            ),
          ),
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: Text(c.t('Отмена', 'Cancel')),
        ),
        FilledButton(
          onPressed: working ? null : save,
          child: Text(c.t('Сохранить', 'Save')),
        ),
      ],
    );
  }
}
