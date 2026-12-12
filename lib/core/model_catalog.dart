import 'models.dart';

int? tokenLimit(dynamic value) {
  final n = value is int ? value : int.tryParse('$value');
  return n != null && n > 0 ? n : null;
}

class ServiceModel {
  const ServiceModel(
    this.id, {
    this.limit,
    this.loaded = false,
    this.preferred = false,
  });
  final String id;
  final int? limit;
  final bool loaded, preferred;
}

class ModelCatalog {
  ModelCatalog(this.models);
  final List<ServiceModel> models;

  factory ModelCatalog.parse(Json data, String provider) {
    final models = <String, ServiceModel>{};
    for (final entry in rows(data['data'] ?? data['models'])) {
      final id = str(entry['id']).trim();
      final architecture = entry['architecture'];
      final output =
          entry['output_modalities'] ??
          (architecture is Map ? architecture['output_modalities'] : null);
      if (id.isEmpty ||
          (output is List && !output.contains('text')) ||
          ['embedding', 'rerank', 'decision'].contains(entry['type']) ||
          RegExp(
            r'embed|rerank|(^|[-/])(whisper|tts|dall-e|moderation|realtime|transcribe|sora)(-|$)',
            caseSensitive: false,
          ).hasMatch(id)) {
        continue;
      }
      if (provider == 'openai' &&
          (RegExp(
                r'-(image|instruct|audio|codex|deep-research|pro)(-|$)',
              ).hasMatch(id) ||
              !(id.startsWith('gpt-') ||
                  id.startsWith('chatgpt-') ||
                  id.startsWith('ft:') ||
                  RegExp(r'^o[1-9]').hasMatch(id)))) {
        continue;
      }
      final meta = entry['meta'];
      final status = entry['status'];
      models[id] = ServiceModel(
        id,
        loaded:
            (status is Map ? status['value'] : status) == 'loaded' ||
            entry['loaded'] == true,
        preferred: entry['default'] == true || data['default_model'] == id,
        limit:
            tokenLimit(entry['loaded_context_length']) ??
            tokenLimit(meta is Map ? meta['n_ctx'] : null) ??
            tokenLimit(entry['max_model_len']) ??
            tokenLimit(entry['context_length']) ??
            tokenLimit(entry['context_window']) ??
            tokenLimit(entry['n_ctx']),
      );
    }
    return ModelCatalog(models.values.toList());
  }

  ServiceModel? select(Connection c) {
    if (!c.autoModel) return models.where((m) => m.id == c.model).firstOrNull;
    final loaded = models.where((m) => m.loaded);
    final pool = loaded.isEmpty ? models : loaded;
    return pool.where((m) => m.preferred).firstOrNull ??
        pool.where((m) => m.id == c.model).firstOrNull ??
        pool.firstOrNull;
  }

  void apply(Connection c) {
    final selected = select(c);
    if (selected == null) {
      if (c.autoModel) throw const FormatException('No chat models available');
      c.observedModel = '';
      c.reportedLimit = null;
    } else {
      c.record(selected.id, selected.limit);
    }
  }
}
