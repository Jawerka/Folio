import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio/core/api.dart';
import 'package:folio/core/models.dart';

void main() {
  for (final provider in ['openai', 'deepseek']) {
    test(
      '$provider profile sends authenticated OpenAI-compatible requests',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final prefs = Preferences()..provider = provider;
        final expectedPath = Uri.parse(prefs.connection.url).path;
        prefs.connection.url = 'http://127.0.0.1:${server.port}$expectedPath';
        final api = Api();
        addTearDown(() async {
          api.close();
          await server.close(force: true);
        });
        final requests = <String>[];
        server.listen((req) async {
          expect(req.headers.value('Authorization'), 'Bearer example-key');
          requests.add('${req.method} ${req.uri.path}');
          if (req.method == 'GET') {
            req.response.write(
              jsonEncode({
                'data': [
                  {'id': prefs.connection.model},
                ],
              }),
            );
          } else {
            final body = jsonDecode(await utf8.decoder.bind(req).join());
            expect(body['model'], prefs.connection.model);
            expect(body['stream'], true);
            expect(body['messages'].single['content'], 'Hello');
            req.response.headers.contentType = ContentType(
              'text',
              'event-stream',
              charset: 'utf-8',
            );
            for (final token in ['One', ' two']) {
              req.response.writeln(
                'data: ${jsonEncode({
                  'choices': [
                    {
                      'delta': {'content': token},
                    },
                  ],
                })}\n',
              );
            }
            req.response.writeln('data: [DONE]\n');
          }
          await req.response.close();
        });
        expect(await api.models(prefs.connection, 'example-key'), [
          prefs.connection.model,
        ]);
        expect(
          await api.complete(prefs.connection, 'example-key', [
            {'role': 'user', 'content': 'Hello'},
          ]).join(),
          'One two',
        );
        expect(requests, [
          'GET $expectedPath/models',
          'POST $expectedPath/chat/completions',
        ]);
      },
    );
  }
}
