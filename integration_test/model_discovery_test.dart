import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:integration_test/integration_test.dart';
import 'package:folio/core/models.dart';
import 'package:folio/core/store.dart';
import 'package:folio/main.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  FlutterSecureStorage.setMockInitialValues({});
  testWidgets(
    'A server model swap changes the next request and its history budget',
    (tester) async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final requests = <Json>[];
      var active = 'first-chat', limit = 65536;
      server.listen((req) async {
        if (req.uri.path == '/v1/models') {
          req.response.headers.contentType = ContentType.json;
          req.response.write(
            jsonEncode({
              'data': [
                {'id': 'embedding-test', 'loaded': true},
                {
                  'id': active,
                  'status': {'value': 'loaded'},
                  'context_length': limit,
                },
              ],
            }),
          );
        } else if (req.uri.path == '/v1/chat/completions') {
          requests.add(jsonDecode(await utf8.decoder.bind(req).join()) as Json);
          req.response.headers.contentType = ContentType(
            'text',
            'event-stream',
          );
          req.response.writeln(
            'data: {"choices":[{"delta":{"content":"OK"},"finish_reason":"stop"}]}\n',
          );
          req.response.writeln('data: [DONE]\n');
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      });
      final temp = Directory.systemTemp.createTempSync('folio-model-swap-');
      final lib = Library(temp)..open(), prefs = Preferences();
      prefs.connection.url = 'http://127.0.0.1:${server.port}/v1';
      final project = lib.seed('Игрок')..memoryEvery = 0;
      final story = project.stories.single;
      for (var i = 0; i < 30; i++) {
        story.turns.add(
          Turn(
            i.isEven ? 'user' : 'assistant',
            'Пост $i. ${'Туман поднимается над рекой. ' * 10}',
          ),
        );
      }
      try {
        await tester.pumpWidget(
          Folio(lib: lib, prefs: prefs, projects: [project]),
        );
        Future<void> waitFor(bool Function() check) async {
          final until = DateTime.now().add(const Duration(seconds: 15));
          while (!check() && DateTime.now().isBefore(until)) {
            await tester.pump(const Duration(milliseconds: 32));
            expect(find.byType(SnackBar), findsNothing);
          }
          expect(check(), isTrue);
        }

        Future<void> send() async {
          final before = story.turns.length;
          await tester.enterText(find.byType(TextField), 'Продолжим путь.');
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await waitFor(() => story.turns.length == before + 2);
        }

        await waitFor(
          () => prefs.connection.model == active && prefs.contextLimit == limit,
        );
        await send();
        active = 'second-chat';
        limit = 2048;
        await send();
        expect(requests.map((r) => r['model']), ['first-chat', 'second-chat']);
        expect(
          (requests.last['messages'] as List).length,
          lessThan((requests.first['messages'] as List).length),
        );
        expect(lib.loadPrefs().contextLimit, 2048);
        expect(find.text('second-chat'), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      } finally {
        await server.close(force: true);
        lib.close();
        temp.deleteSync(recursive: true);
      }
    },
  );
}
