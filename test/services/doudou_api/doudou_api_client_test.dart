import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:doudou/services/doudou_api/doudou_api_client.dart';
import 'package:doudou/services/doudou_api/models.dart';
import 'package:doudou/services/doudou_api/token_store.dart';
import 'package:flutter_test/flutter_test.dart';

class _RecordedRequest {
  _RecordedRequest(this.method, this.uri, this.body, this.headers);

  final String method;
  final Uri uri;
  final dynamic body;
  final Map<String, dynamic> headers;
}

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);

  final List<_RecordedRequest> requests = [];
  final ResponseBody Function(_RecordedRequest request) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    dynamic body;
    if (requestStream != null) {
      final chunks = await requestStream.toList();
      final bytes = chunks.expand((chunk) => chunk).toList();
      if (bytes.isNotEmpty) body = jsonDecode(utf8.decode(bytes));
    }
    final request = _RecordedRequest(
      options.method,
      Uri.parse(options.path),
      body,
      options.headers,
    );
    requests.add(request);
    return handler(request);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object value, [int status = 200]) => ResponseBody.fromString(
      jsonEncode(value),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType]
      },
    );

Map<String, dynamic> _loginPayload() => {
      'token': 'opaque-token',
      'expires_at': '2030-01-01T00:00:00Z',
      'user': {
        'id': 'user-1',
        'username': 'alice',
        'role': 'admin',
        'disabled_at': null,
      },
    };

void main() {
  test('normalizes base urls', () {
    expect(DoudouApiClient.normalizeBaseUrl(' example.com/ '),
        'http://example.com');
    expect(DoudouApiClient.normalizeBaseUrl('https://example.com///'),
        'https://example.com');
  });

  test('login stores the opaque token and sends credentials once', () async {
    late _FakeAdapter adapter;
    adapter = _FakeAdapter((request) {
      if (request.uri.path == '/api/v1/auth/login') {
        return _json(_loginPayload());
      }
      return _json({}, 404);
    });
    final dio = Dio()..httpClientAdapter = adapter;
    final client =
        DoudouApiClient(baseUrl: 'https://server.example/', dio: dio);

    final result = await client.login(
      username: 'alice',
      password: 'correct horse',
      deviceName: 'linux',
    );

    expect(result.token, 'opaque-token');
    expect(client.token, 'opaque-token');
    expect(adapter.requests, hasLength(1));
    expect(adapter.requests.single.method, 'POST');
    expect(adapter.requests.single.uri.host, 'server.example');
    expect(adapter.requests.single.body['username'], 'alice');
    expect(adapter.requests.single.body['password'], 'correct horse');
    expect(adapter.requests.single.body['device_name'], 'linux');
  });

  test('authenticated requests send bearer token', () async {
    late _FakeAdapter adapter;
    adapter = _FakeAdapter((request) => _json({
          'id': 'user-1',
          'username': 'alice',
          'role': 'admin',
          'disabled_at': null,
        }));
    final dio = Dio()..httpClientAdapter = adapter;
    final client = DoudouApiClient(
      baseUrl: 'https://server.example',
      dio: dio,
      token: 'stored-token',
    );

    final user = await client.me();

    expect(user.username, 'alice');
    expect(adapter.requests.single.headers['authorization'],
        'Bearer stored-token');
  });

  test('structured server errors keep code status and details', () async {
    final adapter = _FakeAdapter((request) => _json({
          'error': {
            'code': 'forbidden',
            'message': 'Admin access required',
            'details': {'role': 'user'},
          }
        }, 403));
    final dio = Dio()..httpClientAdapter = adapter;
    final client = DoudouApiClient(baseUrl: 'https://server.example', dio: dio);

    expect(
      client.users(),
      throwsA(isA<DoudouApiException>()
          .having((e) => e.code, 'code', 'forbidden')
          .having((e) => e.statusCode, 'statusCode', 403)
          .having((e) => e.details, 'details', {'role': 'user'})),
    );
  });

  test('favorites parses cursor pagination and media fields', () async {
    final adapter = _FakeAdapter((request) => _json({
          'items': [
            {
              'id': 'media-1',
              'backend_id': 'backend-1',
              'backend_item_id': 'song-1',
              'kind': 'song',
              'title': 'Track',
              'artists': ['Artist'],
              'album': 'Album',
              'duration_seconds': 201,
              'artwork_url': '/api/v1/media/media-1/artwork',
              'stream_url': '/api/v1/media/media-1/stream',
              'metadata': {'genre': 'rock'},
            }
          ],
          'next_cursor': '50',
        }));
    final dio = Dio()..httpClientAdapter = adapter;
    final client = DoudouApiClient(
        baseUrl: 'https://server.example', dio: dio, token: 'token');

    final page = await client.favorites(limit: 50);

    expect(page.nextCursor, '50');
    expect(page.items.single.backendItemId, 'song-1');
    expect(page.items.single.durationSeconds, 201);
    expect(page.items.single.metadata['genre'], 'rock');
    expect(adapter.requests.single.uri.queryParameters['limit'], '50');
  });

  test('playlist item submission sends backend identity not proxied urls',
      () async {
    late _FakeAdapter adapter;
    adapter = _FakeAdapter((request) => _json({
          'id': 'media-1',
          'backend_id': 'backend-1',
          'backend_item_id': 'song-1',
          'kind': 'song',
          'title': 'Track',
          'artists': ['Artist'],
          'stream_url': '/api/v1/media/media-1/stream',
          'metadata': {},
        }, 201));
    final dio = Dio()..httpClientAdapter = adapter;
    final client = DoudouApiClient(
        baseUrl: 'https://server.example', dio: dio, token: 'token');
    final media = ApiMediaItem(
      id: 'media-1',
      backendId: 'backend-1',
      backendItemId: 'song-1',
      kind: 'song',
      title: 'Track',
      artists: const ['Artist'],
      streamUrl: '/api/v1/media/media-1/stream',
    );

    await client.addPlaylistItem('playlist-1', media);

    final sent = adapter.requests.single.body['media'] as Map<String, dynamic>;
    expect(sent['backend_id'], 'backend-1');
    expect(sent['backend_item_id'], 'song-1');
    expect(sent.containsKey('stream_url'), isFalse);
    expect(
        adapter.requests.single.uri.path, '/api/v1/playlists/playlist-1/items');
  });

  test('download report sends device media state and size', () async {
    final adapter = _FakeAdapter((request) => _json({}, 204));
    final dio = Dio()..httpClientAdapter = adapter;
    final client = DoudouApiClient(
        baseUrl: 'https://server.example', dio: dio, token: 'token');
    final media = ApiMediaItem(
      id: 'media-1',
      backendId: 'backend-1',
      backendItemId: 'song-1',
      kind: 'song',
      title: 'Track',
      artists: const ['Artist'],
      streamUrl: '/api/v1/media/media-1/stream',
    );

    await client.putDownload(
      deviceId: 'linux-device',
      media: media,
      state: 'complete',
      fileSize: 12345,
    );

    final request = adapter.requests.single;
    expect(request.method, 'PUT');
    expect(request.uri.path, '/api/v1/downloads');
    expect(request.body['device_id'], 'linux-device');
    expect(request.body['state'], 'complete');
    expect(request.body['file_size'], 12345);
    expect(request.body['media']['backend_id'], 'backend-1');
    expect(request.body['media'].containsKey('stream_url'), isFalse);
  });

  test('playback state endpoints parse history progress and downloads',
      () async {
    final media = {
      'id': 'media-1',
      'backend_id': 'backend-1',
      'backend_item_id': 'song-1',
      'kind': 'song',
      'title': 'Track',
      'artists': ['Artist'],
      'stream_url': '/api/v1/media/media-1/stream',
      'metadata': {},
    };
    final adapter = _FakeAdapter((request) {
      if (request.uri.path == '/api/v1/playback/history') {
        return _json({
          'items': [
            {
              'id': 'history-1',
              'media': media,
              'played_at': '2026-01-01T00:00:00Z',
              'position_ms': 12000,
              'device_id': 'linux',
            }
          ],
          'next_cursor': null,
        });
      }
      if (request.uri.path == '/api/v1/playback/progress') {
        return _json({
          'items': [
            {
              'media': media,
              'position_ms': 15000,
              'duration_ms': 201000,
              'device_id': 'linux',
              'updated_at': '2026-01-01T00:01:00Z',
            }
          ],
          'next_cursor': '50',
        });
      }
      return _json([
        {
          'device_id': 'linux',
          'media': media,
          'state': 'complete',
          'file_size': 12345,
          'updated_at': '2026-01-01T00:02:00Z',
        }
      ]);
    });
    final dio = Dio()..httpClientAdapter = adapter;
    final client = DoudouApiClient(
        baseUrl: 'https://server.example', dio: dio, token: 'token');

    final history = await client.history(limit: 50);
    final progress = await client.progress(limit: 50);
    final downloads = await client.downloads(deviceId: 'linux');

    expect(history.items.single.positionMs, 12000);
    expect(history.items.single.media.backendItemId, 'song-1');
    expect(progress.items.single.positionMs, 15000);
    expect(progress.nextCursor, '50');
    expect(downloads.single.state, 'complete');
    expect(downloads.single.fileSize, 12345);
    expect(adapter.requests.last.uri.queryParameters['device_id'], 'linux');
  });

  test('meta parses capabilities security warnings and update state', () async {
    final adapter = _FakeAdapter((request) => _json({
          'server_version': '24.1.0',
          'api_version': '1.0.0',
          'minimum_client_version': '24.0.0',
          'capabilities': ['library.playlists', 'events.sse'],
          'setup_required': false,
          'security_warnings': ['plain_http_public_url'],
          'update': {
            'capable': true,
            'latest_version': '24.2.0',
            'update_available': true,
          },
        }));
    final dio = Dio()..httpClientAdapter = adapter;
    final client = DoudouApiClient(baseUrl: 'https://server.example', dio: dio);

    final meta = await client.meta();

    expect(meta.serverVersion, '24.1.0');
    expect(meta.capabilities, contains('events.sse'));
    expect(meta.securityWarnings, ['plain_http_public_url']);
    expect(meta.updateCapable, isTrue);
    expect(meta.latestVersion, '24.2.0');
    expect(meta.updateAvailable, isTrue);
  });

  test(
      'sessions downloads admin and upstream playlist methods use their routes',
      () async {
    late _FakeAdapter adapter;
    adapter = _FakeAdapter((request) {
      if (request.uri.path == '/api/v1/auth/sessions') {
        return _json([
          {
            'id': 'session-1',
            'user_id': 'user-1',
            'device_name': 'Linux',
            'created_at': '2026-01-01T00:00:00Z',
            'expires_at': '2030-01-01T00:00:00Z',
            'last_seen_at': '2026-01-02T00:00:00Z',
            'last_ip': '192.168.1.2',
            'current': true,
          }
        ]);
      }
      if (request.uri.path == '/api/v1/downloads/summary') {
        return _json({
          'device_id': 'linux',
          'total_records': 3,
          'complete_records': 2,
          'missing_records': 1,
          'total_bytes': 12345,
        });
      }
      if (request.uri.path == '/api/v1/backends/backend-1/playlists') {
        return _json({'id': 'upstream-1'}, 201);
      }
      return _json({}, 204);
    });
    final dio = Dio()..httpClientAdapter = adapter;
    final client = DoudouApiClient(
        baseUrl: 'https://server.example', dio: dio, token: 'token');

    final sessions = await client.sessions();
    final summary = await client.downloadSummary(deviceId: 'linux');
    final upstreamId = await client
        .createUpstreamPlaylist('backend-1', 'Road trip', songIds: ['song-1']);
    await client.addUpstreamPlaylistItems('backend-1', upstreamId, ['song-2']);
    await client
        .removeUpstreamPlaylistItems('backend-1', upstreamId, ['song-2']);
    await client.revokeSession('session-1');
    await client.runServerUpdate();
    await client.runServerRollback();
    await client.restartServer();

    expect(sessions.single.current, isTrue);
    expect(sessions.single.lastIp, '192.168.1.2');
    expect(summary.missingRecords, 1);
    expect(upstreamId, 'upstream-1');
    expect(
        adapter.requests
            .map((request) => '${request.method} ${request.uri.path}')
            .toList(),
        containsAll([
          'DELETE /api/v1/auth/sessions/session-1',
          'POST /api/v1/backends/backend-1/playlists/upstream-1/items',
          'DELETE /api/v1/backends/backend-1/playlists/upstream-1/items',
          'POST /api/v1/admin/update',
          'POST /api/v1/admin/rollback',
          'POST /api/v1/admin/restart',
        ]));
  });

  test('event stream parses ids names and json payloads', () async {
    final adapter = _FakeAdapter((request) => ResponseBody.fromString(
          'event: ready\n'
          'data: {"revision":4}\n'
          '\n'
          'event: playlists\n'
          'id: 5\n'
          'data: {"revision":5,"aggregate":"playlists"}\n'
          '\n',
          200,
          headers: {
            Headers.contentTypeHeader: ['text/event-stream']
          },
        ));
    final dio = Dio()..httpClientAdapter = adapter;
    final client = DoudouApiClient(
        baseUrl: 'https://server.example', dio: dio, token: 'token');

    final events = await client.events(since: 3).toList();

    expect(events, hasLength(2));
    expect(events.first.name, 'ready');
    expect(events.first.revision, 4);
    expect(events.last.name, 'playlists');
    expect(events.last.id, '5');
    expect(adapter.requests.single.uri.queryParameters['since'], '3');
    expect(adapter.requests.single.headers['accept'], 'text/event-stream');
  });

  test('parseDoudouSseEvent joins multiline data and ignores comments', () {
    final event = parseDoudouSseEvent(
        ': ping\nevent: library\ndata: {"revision":\ndata: 6}\nid: 6');

    expect(event, isNotNull);
    expect(event!.name, 'library');
    expect(event.revision, 6);
    expect(parseDoudouSseEvent(': ping'), isNull);
  });
  test('connection failures include the underlying cause in the message',
      () async {
    final adapter = _FakeAdapter((request) {
      throw DioException(
        requestOptions: RequestOptions(),
        type: DioExceptionType.connectionError,
        error: 'Connection refused',
      );
    });
    final dio = Dio()..httpClientAdapter = adapter;
    final client =
        DoudouApiClient(baseUrl: 'https://server.example', dio: dio);

    try {
      await client.meta();
      fail('expected a DoudouApiException');
    } on DoudouApiException catch (e) {
      expect(e.message, contains('Connection refused'));
    }
  });

  test('memory token store round trips and deletes tokens', () async {
    final store = MemoryDoudouTokenStore();

    await store.write('server', 'token');
    expect(await store.read('server'), 'token');
    await store.delete('server');
    expect(await store.read('server'), isNull);
  });
}
