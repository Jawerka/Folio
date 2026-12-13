import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:path/path.dart' as p;
import 'models.dart';
import 'model_catalog.dart';
import 'store.dart';

Uri serviceUri(String base, String path) {
  final uri = Uri.tryParse(base.trim().replaceFirst(RegExp(r'/+$'), ''));
  if (uri == null ||
      !['http', 'https'].contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      uri.userInfo.isNotEmpty) {
    throw const FormatException('Invalid server URL');
  }
  return uri.replace(path: '${uri.path}/$path');
}

class Api {
  final _client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  void close() => _client.close(force: true);
  Future<HttpClientResponse> _request(
    Uri url, {
    Json? body,
    String key = '',
  }) async {
    final req = await _client.openUrl(body == null ? 'GET' : 'POST', url);
    req.followRedirects = false;
    if (key.isNotEmpty) req.headers.set('Authorization', 'Bearer $key');
    if (body != null) {
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(body));
    }
    final res = await req.close().timeout(const Duration(minutes: 10));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      final msg = await res.transform(utf8.decoder).join();
      throw HttpException(
        'HTTP ${res.statusCode} · ${msg.length > 700 ? msg.substring(0, 700) : msg}',
      );
    }
    return res;
  }

  Future<Json> _json(Uri u, {Json? body, String key = ''}) async {
    final res = await _request(u, body: body, key: key);
    final value = jsonDecode(
      await res
          .timeout(const Duration(minutes: 5))
          .transform(utf8.decoder)
          .join(),
    );
    if (value is! Map) throw const FormatException('Expected a JSON object');
    return Json.from(value);
  }

  Future<List<String>> models(Connection conn, String key) async {
    final result = await _json(serviceUri(conn.url, 'models'), key: key);
    return rows(
      result['data'],
    ).map((v) => str(v['id'])).where((s) => s.isNotEmpty).toList();
  }

  Future<ModelCatalog> catalog(Preferences s, String key) async {
    final conn = s.connection, url = serviceUri(conn.url, 'models');
    final data = await _json(url, key: key).timeout(const Duration(seconds: 6));
    final catalog = ModelCatalog.parse(
      data,
      url.host == 'api.openai.com' ? 'openai' : 'compatible',
    );
    final selected = catalog.select(conn);
    if (s.provider != 'local' ||
        catalog.models.isEmpty ||
        (selected?.limit != null &&
            (!conn.autoModel ||
                selected!.loaded ||
                catalog.models.length == 1))) {
      return catalog;
    }

    // Keep an installation's reverse proxy path and credentials on the same origin.
    final root = url.replace(
      path: url.path.replaceFirst(RegExp(r'/(?:v1/)?models$'), '/'),
    );
    Future<Json?> optional(String path) async {
      try {
        return await _json(
          root.resolve(path),
          key: key,
        ).timeout(const Duration(seconds: 2));
      } on Exception {
        return null;
      }
    }

    final props = await optional('props');
    final generation = props?['default_generation_settings'];
    final size = tokenLimit(generation is Map ? generation['n_ctx'] : null);
    final alias = str(props?['model_alias']);
    if (size != null &&
        (catalog.models.any((m) => m.id == alias) ||
            (alias.isEmpty && catalog.models.length == 1))) {
      return ModelCatalog([
        for (final m in catalog.models)
          if (m.id == alias || alias.isEmpty)
            ServiceModel(m.id, loaded: true, limit: size, preferred: true)
          else
            m,
      ]);
    }
    final native = await optional('api/v1/models');
    final instances = <ServiceModel>[];
    for (final m in rows(native?['models']).where((m) => m['type'] == 'llm')) {
      for (final instance in rows(m['loaded_instances'])) {
        final id = str(instance['id']);
        final config = instance['config'];
        if (id.isNotEmpty) {
          instances.add(
            ServiceModel(
              id,
              loaded: true,
              limit: tokenLimit(
                config is Map ? config['context_length'] : null,
              ),
            ),
          );
        }
      }
    }
    return ModelCatalog([
      ...instances,
      ...catalog.models.where((m) => !instances.any((i) => i.id == m.id)),
    ]);
  }

  Stream<String> complete(
    Connection conn,
    String key,
    List<Json> messages, {
    Json? format,
    int? maxTokens,
  }) async* {
    final limitKey = Uri.tryParse(conn.url)?.host == 'api.openai.com'
        ? 'max_completion_tokens'
        : 'max_tokens';
    final res = await _request(
      serviceUri(conn.url, 'chat/completions'),
      key: key,
      body: {
        'model': conn.model,
        'stream': true,
        'messages': messages,
        limitKey: ?maxTokens,
        'response_format': ?format,
      },
    );
    var stopped = false, received = false;
    await for (final line
        in res
            .timeout(const Duration(minutes: 3))
            .transform(utf8.decoder)
            .transform(const LineSplitter())) {
      if (!line.startsWith('data:')) continue;
      final data = line.substring(5).trim();
      if (data == '[DONE]') {
        stopped = true;
        break;
      }
      if (data.isEmpty) continue;
      final j = jsonDecode(data) as Map;
      if (j['error'] != null) throw HttpException(j['error'].toString());
      final choices = rows(j['choices']);
      if (choices.isEmpty) continue;
      final value = str(choices.first['delta']?['content']);
      if (maxTokens != null && choices.first['finish_reason'] == 'length') {
        throw const HttpException('Summary exceeded the response limit');
      }
      if (choices.first['finish_reason'] != null) stopped = true;
      if (value.isNotEmpty) {
        received = true;
        yield value;
      }
    }
    if (!received) throw const HttpException('Empty model response');
    if (!stopped) throw const HttpException('Incomplete model response');
  }

  Future<String> stringList(
    Preferences s,
    String key,
    List<Json> messages,
  ) async {
    final format = s.provider == 'deepseek'
        ? {'type': 'json_object'}
        : {
            'type': 'json_schema',
            'json_schema': {
              'name': 'string_list',
              'strict': true,
              'schema': {
                'type': 'object',
                'properties': {
                  'items': {
                    'type': 'array',
                    'items': {'type': 'string'},
                  },
                },
                'required': ['items'],
                'additionalProperties': false,
              },
            },
          };
    try {
      return await complete(s.connection, key, messages, format: format).join();
    } on HttpException catch (e) {
      if (!RegExp(r'HTTP (400|422)').hasMatch(e.message) ||
          !RegExp(
            'response_format|json_schema|json_object',
            caseSensitive: false,
          ).hasMatch(e.message)) {
        rethrow;
      }
      return complete(s.connection, key, messages).join();
    }
  }

  Future<Uint8List> illustrate(
    String base,
    String prompt, {
    required int width,
    required int height,
    int steps = 24,
  }) async {
    final result = await _json(
      serviceUri(base, 'sdapi/v1/txt2img'),
      body: {
        'prompt': prompt,
        'width': width,
        'height': height,
        'steps': steps,
        'cfg_scale': 5.0,
        'seed': -1,
        'sampler_name': 'Euler',
        'batch_size': 1,
        'n_iter': 1,
        'do_not_save_samples': true,
        'do_not_save_grid': true,
      },
    );
    final images = result['images'] as List?;
    if (images == null || images.isEmpty) {
      throw const HttpException('No image returned');
    }
    return base64Decode((images.first as String).split(',').last);
  }
}

int tokenEstimate(String value) => (utf8.encode(value).length / 3).ceil();
int turnEstimate(Turn t) =>
    6 +
    tokenEstimate(t.text) +
    (t.author == null ? 0 : tokenEstimate('[${t.author}]\n')) +
    t.files.fold<int>(0, (n, f) => n + (f.video ? 4096 : 1024));

class ContextPlan {
  ContextPlan(
    this.system,
    this.recent,
    this.foundation,
    this.factTokens,
    this.archiveTokens,
    this.historyTokens,
    this.limit,
    this.reserve,
    this.omitted,
  );
  final String system;
  final List<Turn> recent;
  final int foundation,
      factTokens,
      archiveTokens,
      historyTokens,
      limit,
      reserve,
      omitted;
  int get total => foundation + factTokens + archiveTokens + historyTokens;
  bool get fits => total + reserve <= limit;
}

List<Lore> activeLore(
  Project project,
  Story story,
  String draft, {
  int? before,
}) {
  final latest = story
      .contextTurns(before ?? story.turns.length)
      .reversed
      .take(4)
      .map((m) => m.text)
      .join('\n');
  return project.lore.where((e) => e.matches('$latest\n$draft')).toList();
}

ContextPlan planContext(
  Library lib,
  Project project,
  Story story,
  Preferences settings, {
  int? before,
  String draft = '',
  String? playerTask,
}) {
  if (!project.stories.contains(story)) {
    throw StateError('Story outside project');
  }
  final end = before ?? story.turns.length, character = project.character;
  final history = story.contextTurns(end);
  final player = lib.playerFor(story);
  final compacted = story.summary != null && end >= story.summary!.end;
  final base = [
    if (playerTask == null)
      'Play ${character.name} in a collaborative fictional story. The human plays ${player.name}. Write only your character and the scene. Respond in the language of the latest player message. Default: ${settings.language}.'
    else
      'You are the human player’s writing assistant. The player controls ${player.name}. The other character is ${character.name}. Use the card and the conversation as reference. Write only the player’s words or actions, in the voice of ${player.name}, without deciding the other character’s response. Match the language of the passage or recent scene unless the player requests another language. Default: ${settings.language}.',
    if (player.bio.isNotEmpty)
      'Player character — ${player.name}:\n${character.expand(player.bio, player.name)}',
    for (final key in [
      'description',
      'personality',
      'scenario',
      'system_prompt',
      'mes_example',
      'post_history_instructions',
    ])
      if (str(character.data[key]).trim().isNotEmpty)
        '$key:\n${character.expand(str(character.data[key]), player.name)}',
    for (final f in lib.documents(project))
      'World document — ${p.relative(f.path, from: lib.dir(project).path)}:\n${character.expand(f.readAsStringSync(), player.name)}',
    for (final entry in activeLore(project, story, draft, before: end))
      'World entry:\n${character.expand(entry.content, player.name)}',
    'Current story: ${story.title}.',
    if (playerTask == null) 'Continue the current conversation.',
  ].join('\n\n');
  final facts = <String>{
    for (final scene in project.stories)
      for (final batch in scene.memory)
        if (scene != story ||
            (batch.end <= end &&
                (!compacted ||
                    batch.end <= 1 ||
                    batch.start >= story.summary!.end)))
          for (final fact in batch.facts) '${scene.title} · $fact',
  };
  final factText = facts.isEmpty
      ? ''
      : '\n\nEstablished facts:\n${facts.join('\n')}';
  final foundation =
          tokenEstimate(base) +
          8 +
          (playerTask == null ? 0 : tokenEstimate(playerTask) + 6),
      factTokens = tokenEstimate(factText);
  final limit = settings.contextLimit, reserve = (limit ~/ 8).clamp(1, 2048);
  final budget = limit - reserve - foundation - factTokens;
  final currentSize = history.fold<int>(0, (n, t) => n + turnEstimate(t));
  final otherSize = project.stories
      .where((s) => s != story)
      .fold<int>(
        0,
        (n, s) =>
            n +
            s.turns.fold<int>(
              0,
              (v, t) =>
                  v +
                  tokenEstimate(
                    s.title + t.text + t.files.map((f) => f.label).join(', '),
                  ) +
                  18,
            ),
      );
  final recentBudget = currentSize + otherSize <= budget
      ? budget
      : (budget * .75).floor();
  var first = history.length, historyTokens = 0;
  // Reserve some room for relevant older events when the active story is long.
  while (first > 0) {
    final cost = turnEstimate(history[first - 1]);
    if (playerTask == null &&
        !compacted &&
        first != history.length &&
        historyTokens + cost > recentBudget) {
      break;
    }
    first--;
    historyTokens += cost;
  }
  final recent = history.sublist(first);
  Set<String> terms(String text) => RegExp(
    r'[\p{L}\p{N}]{3,}',
    unicode: true,
  ).allMatches(text.toLowerCase()).map((m) => m[0]!).take(256).toSet();
  final question = draft.trim().isNotEmpty
      ? draft
      : history.reversed.where((t) => t.role == 'user').firstOrNull?.text ?? '';
  final primary = terms(question);
  final keywords = {
    ...primary,
    ...terms(history.reversed.take(2).map((t) => t.text).join(' ')),
  };
  final frequency = <String, int>{};
  final records = <(Story, int, String, Set<String>)>[];
  for (final scene in project.stories) {
    final stop = scene == story ? first : scene.turns.length;
    for (var i = 0; i < stop; i++) {
      final turn = scene.turns[i];
      final record =
          '[${scene.title} #${i + 1}] ${turn.author ?? (turn.role == 'user' ? lib.playerFor(scene).name : turn.role)}: ${turn.text} ${turn.files.map((f) => f.label).join(', ')}';
      final lower = record.toLowerCase(),
          matched = keywords.where(lower.contains).toSet();
      for (final term in matched) {
        frequency[term] = (frequency[term] ?? 0) + 1;
      }
      records.add((scene, i, record, matched));
    }
  }
  final candidates = [
    for (final entry in records)
      (
        entry.$1,
        entry.$2,
        entry.$3,
        entry.$4.fold<int>(
          0,
          (n, term) =>
              n +
              ((primary.contains(term) ? 8 : 1) * (records.length + 1) * 100) ~/
                  (frequency[term]! + 1),
        ),
      ),
  ];
  candidates.sort((a, b) {
    final byScore = b.$4.compareTo(a.$4);
    if (byScore != 0) return byScore;
    final byTime = b.$1.turns[b.$2].time.compareTo(a.$1.turns[a.$2].time);
    if (byTime != 0) return byTime;
    final byScene = a.$1.id.compareTo(b.$1.id);
    return byScene != 0 ? byScene : b.$2.compareTo(a.$2);
  });
  final kept = <(Story, int, String, int)>[];
  var archiveTokens = 0;
  for (final c in candidates) {
    final cost = tokenEstimate('\n${c.$3}') + 1;
    if (historyTokens + archiveTokens + cost + 10 <= budget) {
      kept.add(c);
      archiveTokens += cost;
    }
  }
  kept.sort((a, b) {
    final name = a.$1.id.compareTo(b.$1.id);
    return name != 0 ? name : a.$2.compareTo(b.$2);
  });
  final archive = kept.isEmpty
      ? ''
      : '\n\nEarlier project scenes:\n${kept.map((c) => c.$3).join('\n')}';
  return ContextPlan(
    base + factText + archive,
    recent,
    foundation,
    factTokens,
    tokenEstimate(archive),
    historyTokens,
    limit,
    reserve,
    candidates.length - kept.length,
  );
}

String contextText(
  Library lib,
  Project project,
  Story story,
  Preferences settings, {
  String draft = '',
}) => planContext(lib, project, story, settings, draft: draft).system;

String _mime(String file) => switch (p.extension(file).toLowerCase()) {
  '.jpg' || '.jpeg' => 'image/jpeg',
  '.webp' => 'image/webp',
  '.gif' => 'image/gif',
  '.mp4' || '.m4v' => 'video/mp4',
  '.mov' => 'video/quicktime',
  '.webm' => 'video/webm',
  '.mkv' => 'video/x-matroska',
  '.avi' => 'video/x-msvideo',
  _ => 'image/png',
};
Json _picture(String url) => {
  'type': 'image_url',
  'image_url': {'url': url},
};
Future<List<Json>> _frames(File f) async {
  final probe = await Process.run('ffprobe', [
    '-v',
    'error',
    '-show_entries',
    'format=duration',
    '-of',
    'default=noprint_wrappers=1:nokey=1',
    f.path,
  ]);
  final duration = double.tryParse(probe.stdout.toString().trim());
  if (duration == null || !duration.isFinite || duration <= 0) {
    throw const FormatException('Cannot read video duration');
  }
  final count = duration.ceil().clamp(1, 6), result = <Json>[];
  for (var i = 0; i < count; i++) {
    final at = (duration * i / count).toStringAsFixed(3);
    final frame = await Process.run('ffmpeg', [
      '-v',
      'error',
      '-ss',
      at,
      '-i',
      f.path,
      '-map',
      '0:v:0',
      '-frames:v',
      '1',
      '-vf',
      'scale=768:768:force_original_aspect_ratio=decrease',
      '-f',
      'image2pipe',
      '-c:v',
      'mjpeg',
      'pipe:1',
    ], stdoutEncoding: null);
    final bytes = frame.stdout as List<int>;
    if (frame.exitCode != 0 || bytes.isEmpty) {
      throw const FormatException('Cannot decode video frame');
    }
    result.add({'type': 'text', 'text': '${p.basename(f.path)} • ${at}s'});
    result.add(_picture('data:image/jpeg;base64,${base64Encode(bytes)}'));
  }
  return result;
}

Future<List<Json>> mediaParts(
  Library lib,
  Project project,
  Attachment a,
  Preferences s,
) async {
  final file = lib.media(project, a);
  if (a.video && !(s.provider == 'local' && s.nativeVideo)) {
    return _frames(file);
  }
  final url =
      'data:${_mime(a.file)};base64,${base64Encode(await file.readAsBytes())}';
  return [
    a.video
        ? {
            'type': 'video_url',
            'video_url': {'url': url},
          }
        : _picture(url),
  ];
}

Future<List<Json>> buildMessages(
  Library lib,
  Project project,
  Story story,
  Preferences s, {
  int? before,
  String draft = '',
  String? playerTask,
}) async {
  final plan = planContext(
    lib,
    project,
    story,
    s,
    before: before,
    draft: draft,
    playerTask: playerTask,
  );
  if (!plan.fits) {
    if (playerTask != null) {
      throw StateError(
        s.language == 'ru'
            ? 'История и задание превышают окно модели. Сожмите контекст чата или сократите задание.'
            : 'The story and writing request exceed the model window. Compress the chat or shorten the request.',
      );
    }
    if (story.summary != null &&
        (before ?? story.turns.length) >= story.summary!.end) {
      throw StateError(
        s.language == 'ru'
            ? 'Контекст не помещается. Сожмите новые реплики, сократите сводку или увеличьте окно модели.'
            : 'Context is full. Compress new messages, shorten the summary or increase the model window.',
      );
    }
    throw StateError(
      s.language == 'ru'
          ? 'Карточка, мир, факты и последняя реплика превышают бюджет контекста. Измените бюджет в разделе «Память».'
          : 'Pinned material and the last turn exceed the context budget. Adjust it in Memory.',
    );
  }
  final out = <Json>[
    {'role': 'system', 'content': plan.system},
  ];
  final activeName = lib.playerFor(story).name;
  for (final turn in plan.recent) {
    final text =
        turn.author != null &&
            turn.author !=
                (turn.role == 'user' ? activeName : project.character.name)
        ? '[${turn.author}]\n${turn.text}'
        : turn.text;
    if (turn.files.isEmpty) {
      out.add({'role': turn.role, 'content': text});
      continue;
    }
    final parts = <Json>[];
    if (turn.role == 'assistant' && turn.text.isNotEmpty) {
      out.add({'role': 'assistant', 'content': text});
    }
    parts.add({
      'type': 'text',
      'text': turn.role == 'assistant'
          ? 'Illustration of the scene.'
          : text.isEmpty
          ? 'Describe the attachment.'
          : text,
    });
    for (final file in turn.files) {
      parts.addAll(await mediaParts(lib, project, file, s));
    }
    out.add({'role': 'user', 'content': parts});
  }
  if (playerTask != null) out.add({'role': 'user', 'content': playerTask});
  return out;
}
