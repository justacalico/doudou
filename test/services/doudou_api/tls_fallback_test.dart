import 'dart:convert';
import 'dart:io';

import 'package:doudou/services/doudou_api/doudou_api_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late HttpServer server;
  late int port;

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    port = server.port;
    server.listen((request) {
      request.response.headers.contentType = ContentType.json;
      if (request.uri.path == '/api/v1/meta') {
        request.response.write(jsonEncode({
          'server_version': '0.1.0',
          'api_version': '1',
          'setup_required': false,
        }));
      } else {
        request.response.statusCode = 401;
        request.response.write(jsonEncode({
          'error': {'code': 'unauthorized', 'message': 'Authentication is required'},
        }));
      }
      request.response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
  });

  test('falls back to plain http when the server does not speak tls',
      () async {
    final client = DoudouApiClient(baseUrl: 'https://127.0.0.1:$port');

    final meta = await client.meta();

    expect(meta.serverVersion, '0.1.0');
    expect(client.baseUrl, 'http://127.0.0.1:$port');
  });

  test('adopts http even when the retried request fails at the http level',
      () async {
    final client = DoudouApiClient(baseUrl: 'https://127.0.0.1:$port');

    await expectLater(
      client.me(),
      throwsA(isA<DoudouApiException>()
          .having((e) => e.statusCode, 'statusCode', 401)),
    );
    expect(client.baseUrl, 'http://127.0.0.1:$port');
  });

  test('does not rewrite http urls or mask connection failures', () async {
    final deadPort = server.port;
    await server.close(force: true);
    final client = DoudouApiClient(baseUrl: 'https://127.0.0.1:$deadPort');

    await expectLater(client.meta(), throwsA(isA<DoudouApiException>()));
    expect(client.baseUrl, 'https://127.0.0.1:$deadPort');

    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    port = server.port;
  });

  test('plain http requests skip the fallback entirely', () async {
    final client = DoudouApiClient(baseUrl: 'http://127.0.0.1:$port');

    final meta = await client.meta();

    expect(meta.serverVersion, '0.1.0');
    expect(client.baseUrl, 'http://127.0.0.1:$port');
  });
}
