import 'package:uuid/uuid.dart';

typedef Json = Map<String, dynamic>;
String newId() => const Uuid().v4();
String str(dynamic v) => v is String ? v : '';
List<Json> rows(dynamic v) =>
    v is List ? v.whereType<Map>().map((e) => Json.from(e)).toList() : [];

class PlayerPersona {
  const PlayerPersona(this.id, this.name, this.bio, {this.archived = false});
  final String id, name, bio;
  final bool archived;

  factory PlayerPersona.from(Json j) => PlayerPersona(
    j['id'] as String,
    j['name'] as String,
    str(j['bio']),
    archived: j['archived'] == true,
  );
  Json toJson() => {
    'id': id,
    'name': name,
    'bio': bio,
    if (archived) 'archived': true,
  };
}

class PersonaBook {
  PersonaBook(this.profiles, this.originalId, this.defaultId);
  final List<PlayerPersona> profiles;
  final String originalId, defaultId;
  PlayerPersona? lookup(String id) =>
      profiles.where((p) => p.id == id).firstOrNull;
  PlayerPersona get original => lookup(originalId)!;
  PlayerPersona get defaultProfile => lookup(defaultId)!;
  factory PersonaBook.from(Json j) => PersonaBook(
    rows(j['profiles']).map(PlayerPersona.from).toList(),
    j['originalId'] as String,
    j['defaultId'] as String,
  );
  Json toJson() => {
    'profiles': profiles.map((p) => p.toJson()).toList(),
    'originalId': originalId,
    'defaultId': defaultId,
  };
}

class Character {
  Character(this.data);
  final Json data;
  String get name => str(data['name']);
  String get description => str(data['description']);
  String get greeting => str(data['first_mes']);
  String expand(String text, String player) => text
      .replaceAll(RegExp(r'{{char}}', caseSensitive: false), name)
      .replaceAll(RegExp(r'{{user}}', caseSensitive: false), player);
}

class Lore {
  Lore(this.keys, this.content, {this.enabled = true, this.constant = false});
  List<String> keys;
  String content;
  bool enabled, constant;
  bool matches(String text) =>
      enabled &&
      (constant ||
          keys.any(
            (key) =>
                key.trim().isNotEmpty &&
                text.toLowerCase().contains(key.trim().toLowerCase()),
          ));
  factory Lore.from(Json j) => Lore(
    (j['keys'] as List? ?? []).whereType<String>().toList(),
    str(j['content']),
    enabled: j['enabled'] != false,
    constant: j['constant'] == true,
  );
  Json toJson() => {
    'keys': keys,
    'content': content,
    'enabled': enabled,
    'constant': constant,
  };
}

class Attachment {
  Attachment(this.file, this.label, {this.prompt = '', this.sdPrompt = ''});
  final String prompt, sdPrompt;
  final String file, label;
  bool get video => RegExp(
    r'\.(mp4|webm|mov|mkv|avi|m4v)$',
    caseSensitive: false,
  ).hasMatch(file);
  factory Attachment.from(Json j) => Attachment(
    str(j['file']),
    str(j['label']),
    prompt: str(j['prompt']),
    sdPrompt: str(j['sdPrompt']),
  );
  Json toJson() => {
    'file': file,
    'label': label,
    if (prompt.isNotEmpty) 'prompt': prompt,
    if (sdPrompt.isNotEmpty) 'sdPrompt': sdPrompt,
  };
}

class Turn {
  Turn(
    this.role,
    this.text, {
    List<Attachment>? files,
    DateTime? time,
    this.imageOnly = false,
    this.previousText,
    this.author,
  }) : files = files ?? [],
       time = time ?? DateTime.now();
  final String role;
  String text;
  String? previousText;
  String? author;
  final bool imageOnly;
  final List<Attachment> files;
  final DateTime time;
  factory Turn.from(Json j) {
    final files = rows(j['files']).map(Attachment.from).toList();
    final legacy =
        j['imageOnly'] == null && j['role'] == 'assistant' && files.isNotEmpty;
    return Turn(
      str(j['role']),
      str(j['text']),
      files: legacy
          ? files
                .map((f) => Attachment(f.file, f.label, prompt: str(j['text'])))
                .toList()
          : files,
      previousText: j['previousText'] as String?,
      author: j['author'] as String?,
      imageOnly: legacy || j['imageOnly'] == true,
      time: DateTime.parse(str(j['time'])).toLocal(),
    );
  }
  Json toJson() => {
    'role': role,
    if (author != null) 'author': author,
    'imageOnly': imageOnly,
    if (previousText != null) 'previousText': previousText,
    'text': text,
    'files': files.map((f) => f.toJson()).toList(),
    'time': time.toUtc().toIso8601String(),
  };
}

class FactBatch {
  FactBatch(this.start, this.end, this.facts);
  final int start, end;
  final List<String> facts;
  factory FactBatch.from(Json j) => FactBatch(
    j['start'] as int,
    j['end'] as int,
    (j['facts'] as List).cast<String>(),
  );
  Json toJson() => {'start': start, 'end': end, 'facts': facts};
}

class StorySummary {
  const StorySummary(this.end, this.text);
  // Source turns [1, end) are represented by this text in model requests.
  final int end;
  final String text;
  Json toJson() => {'end': end, 'text': text};
}

class Story {
  Story(
    this.id,
    this.title,
    this.turns, {
    List<FactBatch>? memory,
    this.summary,
    this.persona,
  }) : memory = memory ?? [];
  final List<FactBatch> memory;
  int get covered => memory.isEmpty ? 0 : memory.last.end;
  final String id;
  String title;
  List<Turn> turns;
  StorySummary? summary;
  PlayerPersona? persona;
  bool get canCompress => turns.length - 2 > (summary?.end ?? 1);
  List<Turn> contextTurns(int end) {
    final saved = summary;
    if (saved == null || end < saved.end) {
      return end == turns.length ? turns : turns.sublist(0, end);
    }
    return [
      turns.first,
      Turn('system', saved.text, time: turns[saved.end - 1].time),
      ...turns.getRange(saved.end, end),
    ];
  }

  factory Story.from(String id, Json j) {
    final turns = rows(j['turns']).map(Turn.from).toList();
    final entry = j['summary'];
    final summary = switch (entry) {
      {'end': int end, 'text': String text}
          when end >= 2 && end <= turns.length && text.trim().isNotEmpty =>
        StorySummary(end, text),
      _ => null,
    };
    return Story(
      id,
      str(j['title']),
      turns,
      memory: rows(j['memory']).map(FactBatch.from).toList(),
      summary: summary,
      persona: j['persona'] is Map
          ? PlayerPersona.from(Json.from(j['persona']))
          : null,
    );
  }
  Json toJson() => {
    'title': title,
    if (persona != null) 'persona': persona!.toJson(),
    'turns': turns.map((t) => t.toJson()).toList(),
    if (summary != null) 'summary': summary!.toJson(),
    'memory': memory.map((b) => b.toJson()).toList(),
  };
}

class Project {
  Project(
    this.id,
    this.title,
    this.character, {
    this.portrait = '',
    this.starter = false,
    this.memoryEvery = 8,
    List<Lore>? lore,
    List<Story>? stories,
  }) : lore = lore ?? [],
       stories = stories ?? [];
  final String id;
  String title, portrait;
  final bool starter;
  int memoryEvery;
  Character character;
  List<Lore> lore;
  List<Story> stories;
  factory Project.from(String id, Json j) => Project(
    id,
    str(j['title']),
    Character(Json.from(j['character'] as Map)),
    portrait: str(j['portrait']),
    starter: j['starter'] == true,
    memoryEvery: (j['memoryEvery'] as int? ?? 8).clamp(0, 100),
    lore: rows(j['lore']).map(Lore.from).toList(),
  );
  Json toJson() => {
    'title': title,
    'character': character.data,
    'portrait': portrait,
    'starter': starter,
    'memoryEvery': memoryEvery,
    'lore': lore.map((v) => v.toJson()).toList(),
  };
}

class Connection {
  Connection(this.url, this.model);
  String url, model;
  bool autoModel = true, autoContext = true;
  int manualLimit = 32768;
  String observedUrl = '', observedModel = '';
  int? reportedLimit;
  bool get confirmed =>
      observedUrl == url && observedModel == model && model.isNotEmpty;
  int? get serviceLimit => confirmed ? reportedLimit : null;

  // OpenAI's list endpoint may only return identifiers. Use documented windows
  // from https://developers.openai.com/api/docs/models/ only on OpenAI's endpoint.
  int? get referenceLimit => Uri.tryParse(url)?.host == 'api.openai.com'
      ? switch (model.replaceFirst(RegExp(r'-\d{4}-\d{2}-\d{2}$'), '')) {
          'gpt-4o' || 'gpt-4o-mini' => 128000,
          'gpt-4.1' || 'gpt-4.1-mini' || 'gpt-4.1-nano' => 1047576,
          'gpt-5.4' || 'gpt-5.5' => 1050000,
          'gpt-5-mini' || 'gpt-5.4-mini' => 400000,
          _ => null,
        }
      : null;
  int get contextLimit {
    final ceiling = serviceLimit ?? referenceLimit;
    if (autoContext) return ceiling ?? 4096;
    return ceiling != null && ceiling < manualLimit ? ceiling : manualLimit;
  }

  void record(String id, int? limit) {
    model = observedModel = id;
    observedUrl = url;
    reportedLimit = limit;
  }

  Json toJson() => {
    'url': url,
    'model': model,
    'autoModel': autoModel,
    'autoContext': autoContext,
    'manualLimit': manualLimit,
    'observedUrl': observedUrl,
    'observedModel': observedModel,
    'reportedLimit': reportedLimit,
  };
}

class Preferences {
  String language = 'ru',
      theme = 'dark',
      provider = 'local',
      player = 'Игрок',
      sdUrl = 'http://192.168.88.52:7860',
      projectId = '',
      storyId = '';
  int get contextLimit => connection.contextLimit;
  set contextLimit(int value) {
    connection.manualLimit = value;
    connection.autoContext = false;
  }

  double font = 16;
  bool nativeVideo = true;
  bool writingTools = false, autoSuggest = false;
  final connections = <String, Connection>{
    'local': Connection('http://192.168.88.37:8989/v1', ''),
    'openai': Connection('https://api.openai.com/v1', 'gpt-4o'),
    'deepseek': Connection('https://api.deepseek.com', 'deepseek-flash'),
  };
  Connection get connection => connections[provider]!;
  Json toJson() => {
    'language': language,
    'theme': theme,
    'provider': provider,
    'player': player,
    'sdUrl': sdUrl,
    'font': font,
    'nativeVideo': nativeVideo,
    'writingTools': writingTools,
    'autoSuggest': autoSuggest,
    'projectId': projectId,
    'storyId': storyId,
    'connections': connections.map((k, v) => MapEntry(k, v.toJson())),
  };
  factory Preferences.from(Json j) {
    final s = Preferences();
    s.language = j['language'] == 'en' ? 'en' : 'ru';
    s.theme = ['light', 'dark', 'system'].contains(j['theme'])
        ? j['theme']
        : 'dark';
    if (s.connections.containsKey(j['provider'])) s.provider = j['provider'];
    s.player = j['player'] ?? s.player;
    s.sdUrl = j['sdUrl'] ?? s.sdUrl;
    s.font = (j['font'] as num? ?? 16).clamp(13, 24).toDouble();
    s.nativeVideo = j['nativeVideo'] != false;
    s.writingTools = j['writingTools'] == true;
    s.autoSuggest = j['autoSuggest'] == true;
    s.projectId = str(j['projectId']);
    s.storyId = str(j['storyId']);
    for (final e in s.connections.entries) {
      final v = j['connections']?[e.key];
      final savedLimit = v is Map ? v['manualLimit'] : null;
      e.value.manualLimit =
          (savedLimit as int? ?? j['contextLimit'] as int? ?? 32768).clamp(
            1,
            2147483647,
          );
      if (v is Map) {
        if (v['url'] is String) e.value.url = str(v['url']);
        if (v['model'] is String) e.value.model = str(v['model']);
        e.value.autoModel = v['autoModel'] != false;
        e.value.autoContext = v['autoContext'] != false;
        e.value.observedUrl = str(v['observedUrl']);
        e.value.observedModel = str(v['observedModel']);
        final limit = v['reportedLimit'];
        e.value.reportedLimit = limit is int && limit > 0 ? limit : null;
      }
    }
    return s;
  }
  Preferences();
}
