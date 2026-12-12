import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio/core/api.dart';
import 'package:folio/core/model_catalog.dart';
import 'package:folio/core/models.dart';

void main() {
  test(
    'Loaded chat model and its current runtime window follow server changes',
    () {
      final prefs = Preferences.from({
        'contextLimit': 16384,
        'connections': {
          'local': {'url': 'http://example.test/v1', 'model': 'old'},
        },
      });
      final conn = prefs.connection;
      expect(conn.autoModel && conn.autoContext, isTrue);
      expect(conn.manualLimit, 16384);
      ModelCatalog report(String id, int limit) => ModelCatalog.parse({
        'data': [
          {
            'id': 'old',
            'status': {'value': 'unloaded'},
            'context_length': 65536,
          },
          {'id': 'text-embedding-test', 'loaded': true},
          {
            'id': id,
            'status': {'value': 'loaded'},
            'meta': {'n_ctx': limit},
            'context_length': 262144,
          },
        ],
      }, 'local');
      report('RP-Instruct', 8192).apply(conn);
      expect(conn.model, 'RP-Instruct');
      expect(prefs.contextLimit, 8192);
      report('second', 262144).apply(conn);
      expect(conn.model, 'second');
      expect(prefs.contextLimit, 262144);
      report('second', 1024).apply(conn);
      expect(Preferences.from(prefs.toJson()).contextLimit, 1024);
      conn.autoModel = false;
      conn.model = 'old';
      report('second', 8192).apply(conn);
      expect(conn.model, 'old');
      expect(conn.serviceLimit, 65536);
      conn.url = 'http://another.example/v1';
      expect(conn.serviceLimit, isNull);
      expect(conn.contextLimit, 4096);
    },
  );

  test(
    'Cloud model selection respects chat capability, manual caps and missing metadata',
    () {
      final prefs = Preferences()..provider = 'openai';
      ModelCatalog.parse({
        'data': [
          {'id': 'gpt-image-1'},
          {'id': 'whisper-1'},
          {'id': 'gpt-4o'},
        ],
      }, 'openai').apply(prefs.connection);
      expect(prefs.connection.model, 'gpt-4o');
      expect(prefs.connection.serviceLimit, isNull);
      expect(prefs.contextLimit, 128000);
      prefs.connection.model = 'gpt-5.4-2026-03-05';
      expect(prefs.contextLimit, 1050000);
      prefs.provider = 'deepseek';
      ModelCatalog.parse({
        'data': [
          {
            'id': 'deepseek-chat',
            'context_window': 1000000,
            'max_output_tokens': 8192,
          },
        ],
      }, 'deepseek').apply(prefs.connection);
      expect(prefs.contextLimit, 1000000);
      prefs.contextLimit = 65536;
      expect(prefs.contextLimit, 65536);
      prefs.connection.record('deepseek-chat', 32000);
      expect(prefs.contextLimit, 32000);
      expect(
        () => ModelCatalog([]).apply(prefs.connection),
        throwsFormatException,
      );
    },
  );

  test(
    'Local discovery uses runtime metadata behind a reverse proxy',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
          api = Api();
      addTearDown(() async {
        api.close();
        await server.close(force: true);
      });
      final prefs = Preferences();
      prefs.connection.url = 'http://127.0.0.1:${server.port}/llm/v1';
      var llama = true;
      server.listen((req) async {
        expect(req.headers.value('Authorization'), 'Bearer test');
        final response = switch (req.uri.path) {
          '/llm/v1/models' => {
            'data': [
              {'id': 'model-a'},
              {'id': 'model-b'},
            ],
          },
          '/llm/props' when llama => {
            'model_alias': 'model-b',
            'default_generation_settings': {'n_ctx': 12345},
          },
          '/llm/api/v1/models' => {
            'models': [
              {
                'type': 'llm',
                'key': 'model-a',
                'loaded_instances': [
                  {
                    'id': 'model-a',
                    'config': {'context_length': 9999},
                  },
                ],
              },
            ],
          },
          _ => null,
        };
        req.response.statusCode = response == null ? 404 : 200;
        req.response.write(jsonEncode(response));
        await req.response.close();
      });
      (await api.catalog(prefs, 'test')).apply(prefs.connection);
      expect((prefs.connection.model, prefs.contextLimit), ('model-b', 12345));
      llama = false;
      (await api.catalog(prefs, 'test')).apply(prefs.connection);
      expect((prefs.connection.model, prefs.contextLimit), ('model-a', 9999));
    },
  );
}
