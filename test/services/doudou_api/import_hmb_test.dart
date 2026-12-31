import 'dart:convert';
import 'dart:io';

import 'package:doudou/services/doudou_api/doudou_api_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late HttpServer server;
  late int port;
  List<int>? receivedBody;
  String? receivedPath;
  String? receivedQuery;
  final receivedRequests = <Map<String, Object?>>[];

  setUp(() async {
    receivedBody = null;
    receivedPath = null;
    receivedRequests.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    port = server.port;
    server.listen((request) async {
      receivedPath = request.uri.path;
      receivedQuery = request.uri.query;
      receivedRequests.add({
        'method': request.method,
        'path': request.uri.path,
        'query': request.uri.query,
      });
      receivedBody = await request.expand((chunk) => chunk).toList();
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({
        'imported': 12,
        'skipped': 3,
        'duplicates': 2,
        'failed': 1,
        'messages': ['box X missing'],
      }));
      await request.response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
  });

  test('posts the raw hmb bytes and parses the import report', () async {
    final client = DoudouApiClient(baseUrl: 'http://127.0.0.1:$port');
    client.token = 'tok';

    final report = await client.importHmb([1, 2, 3, 4, 5]);

    expect(receivedPath, '/api/v1/admin/import/hmb');
    expect(receivedQuery, isEmpty);
    expect(receivedBody, [1, 2, 3, 4, 5]);
    expect(report.imported, 12);
    expect(report.skipped, 3);
    expect(report.duplicates, 2);
    expect(report.failed, 1);
    expect(report.messages, ['box X missing']);
  });

  test('uploads large backups in chunks then finishes', () async {
    final client = DoudouApiClient(baseUrl: 'http://127.0.0.1:$port');
    client.token = 'tok';
    final bytes = List<int>.filled(8 * 1024 * 1024 + 100, 7);

    await client.importHmb(bytes, userId: 'user-9');

    final chunkPosts = receivedRequests
        .where((r) => (r['path'] as String).contains('/chunks'))
        .toList();
    expect(chunkPosts.length, 2);
    expect(chunkPosts[0]['query'], 'offset=0');
    expect(chunkPosts[1]['query'], 'offset=${8 * 1024 * 1024}');
    final finishes = receivedRequests
        .where((r) => (r['path'] as String).endsWith('/finish'))
        .toList();
    expect(finishes.length, 1);
    expect(finishes[0]['query'], 'user_id=user-9');
    final singleShots = receivedRequests
        .where((r) => r['path'] == '/api/v1/admin/import/hmb')
        .toList();
    expect(singleShots, isEmpty);
  });

  test('passes the target user id as a query parameter', () async {
    final client = DoudouApiClient(baseUrl: 'http://127.0.0.1:$port');
    client.token = 'tok';

    await client.importHmb([1], userId: 'user-42');

    expect(receivedQuery, 'user_id=user-42');
  });

  test('parses a report with missing fields as zeroed', () async {
    final client = DoudouApiClient(baseUrl: 'http://127.0.0.1:$port');

    server.close(force: true);
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    port = server.port;
    server.listen((request) {
      request.response.headers.contentType = ContentType.json;
      request.response.write('{}');
      request.response.close();
    });
    final rebound = DoudouApiClient(baseUrl: 'http://127.0.0.1:$port');
    final report = await rebound.importHmb([9]);

    expect(report.imported, 0);
    expect(report.messages, isEmpty);
  });
}
