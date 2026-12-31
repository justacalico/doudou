import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:doudou/models/server.dart';
import 'package:doudou/services/backend/backend_capabilities.dart';
import 'package:doudou/services/backend/doudou_server_backend.dart';
import 'package:doudou/services/doudou_api/doudou_api_client.dart';
import 'package:doudou/services/doudou_api/token_store.dart';
import 'package:doudou/services/doudou_auth_flow_service.dart';
import 'package:doudou/services/music_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';

class _RecordedRequest {
  _RecordedRequest(this.method, this.uri, this.body, this.headers);

  final String method;
  final Uri uri;
  final dynamic body;
  final Map<String, dynamic> headers;
}

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter([this.handler]);

  final List<_RecordedRequest> requests = [];
  final ResponseBody Function(_RecordedRequest request)? handler;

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
    return handler?.call(request) ?? _responseFor(request);
  }

  @override
  void close({bool force = false}) {}
}

const backendId = '11111111-1111-4111-8111-111111111111';
const mediaId = '22222222-2222-4222-8222-222222222222';

Map<String, dynamic> mediaPayload() => {
      'id': mediaId,
      'backend_id': backendId,
      'backend_item_id': 'song-1',
      'kind': 'song',
      'title': 'Track',
      'artists': ['Artist'],
      'album': 'Album',
      'album_id': 'album-1',
      'duration_seconds': 201,
      'artwork_url': '/api/v1/media/$mediaId/artwork',
      'stream_url': '/api/v1/media/$mediaId/stream',
      'metadata': {},
    };

ResponseBody jsonBody(Object? value, [int status = 200]) =>
    ResponseBody.fromString(
      jsonEncode(value),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType]
      },
    );

ResponseBody _responseFor(_RecordedRequest request) {
  if (request.uri.path == '/api/v1/auth/login') {
    return jsonBody({
      'token': 'session-token',
      'expires_at': '2030-01-01T00:00:00Z',
      'user': {
        'id': 'user-1',
        'username': 'alice',
        'role': 'user',
        'disabled_at': null,
      },
    });
  }
  if (request.uri.path == '/api/v1/catalog/songs') {
    return jsonBody({
      'items': [mediaPayload()],
      'next_cursor': null
    });
  }
  if (request.uri.path == '/api/v1/favorites') {
    return jsonBody(mediaPayload(), request.method == 'PUT' ? 201 : 200);
  }
  if (request.uri.path == '/api/v1/playback/history' &&
      request.method == 'GET') {
    return jsonBody({
      'items': [
        {
          'id': 'history-1',
          'media': mediaPayload(),
          'played_at': '2026-01-01T00:00:00Z',
          'position_ms': 1000,
          'device_id': 'device',
        }
      ],
      'next_cursor': null,
    });
  }
  if (request.uri.path.startsWith('/api/v1/playback/queue/')) {
    if (request.method == 'GET') {
      return jsonBody({
        'device_id': 'device',
        'media': [mediaPayload()],
        'current_index': 1,
        'position_ms': 4321,
        'updated_at': '2026-01-01T00:00:00Z',
      });
    }
    return jsonBody({
      'device_id': 'device',
      'media': [],
      'current_index': 0,
      'position_ms': 0,
      'updated_at': '2026-01-01T00:00:00Z',
    });
  }
  return ResponseBody.fromString('', 204);
}

class _DirectMusicServices extends MusicServices {
  @override
  // ignore: must_call_super
  void onInit() {}

  @override
  Future<Map<String, dynamic>> search(String query,
      {String? filter,
      String? scope,
      int limit = 30,
      bool ignoreSpelling = false,
      dynamic filterParams}) async {
    return {
      'contents': [
        {
          'videoId': 'yt-song',
          'title': 'Direct result',
          'artists': [
            {'name': 'Direct artist'}
          ],
          'thumbnails': [
            {'url': 'https://i.ytimg.com/vi/yt-song/default.jpg'}
          ],
        }
      ],
    };
  }
}

DoudouServerBackend _makeBackend(_FakeAdapter adapter, DoudouTokenStore store) {
  final server = SettingsServer(
    id: 42,
    name: 'Doudou',
    type: ServerType.doudou,
    serverUrl: 'https://doudou.example',
    username: 'alice',
    password: 'correct horse',
  );
  final dio = Dio()..httpClientAdapter = adapter;
  return DoudouServerBackend(
    server,
    client: DoudouApiClient(baseUrl: server.serverUrl!, dio: dio),
    tokenStore: store,
  );
}

DoudouApiClient _verifyClient(_FakeAdapter adapter) => DoudouApiClient(
      baseUrl: 'https://doudou.example',
      dio: Dio()..httpClientAdapter = adapter,
    );

ResponseBody _unauthorized() => jsonBody({
      'error': {'code': 'unauthorized', 'message': 'Authentication is required'}
    }, 401);

void main() {

  late Directory hiveDir;

  setUpAll(() {
    hiveDir = Directory.systemTemp.createTempSync('doudou_backend_test');
    Hive.init(hiveDir.path);
  });

  tearDownAll(() async {
    await Hive.close();
    if (hiveDir.existsSync()) hiveDir.deleteSync(recursive: true);
  });

  test(
      'uses optimistic catalog capabilities until client direct support is ruled out',
      () async {
    final backend = _makeBackend(_FakeAdapter(), MemoryDoudouTokenStore());

    expect(backend.capabilities, same(BackendCapabilities.youtubeMusic));

    await backend.getHome();

    expect(backend.capabilities, same(BackendCapabilities.doudou));
    expect(backend.capabilities.hasVideos, isFalse);
  });

  test('maps catalog songs to proxied playback metadata', () async {
    final adapter = _FakeAdapter();
    final store = MemoryDoudouTokenStore();
    final backend = _makeBackend(adapter, store);

    final songs = await backend.getLibrarySongs();

    expect(songs, hasLength(1));
    final song = songs.single;
    expect(song['videoId'], 'song-1');
    expect(song['title'], 'Track');
    expect(song['url'], 'https://doudou.example/api/v1/media/$mediaId/stream');
    expect(song['thumbnails'][0]['url'],
        'https://doudou.example/api/v1/media/$mediaId/artwork');
    expect(song['doudouMediaId'], mediaId);
    expect(song['doudouBackendId'], backendId);
    expect(song['serverId'], 42);
    expect(await store.read('https://doudou.example:alice'), 'session-token');
    expect(adapter.requests.map((e) => e.uri.path),
        contains('/api/v1/catalog/songs'));
  });

  test('media auth headers use the session token only for the owning server',
      () async {
    final adapter = _FakeAdapter();
    final backend = _makeBackend(adapter, MemoryDoudouTokenStore());
    await backend.getLibrarySongs();

    final headers = await backend.mediaRequestHeadersFor(
      'https://doudou.example/api/v1/media/$mediaId/stream',
    );

    expect(headers['Authorization'], 'Bearer session-token');
    expect(
        backend.mediaRequestHeaders('https://other.example/file.mp3'), isEmpty);
    expect(
      backend.mediaRequestHeaders(
          'https://doudou.example.evil/api/v1/media/$mediaId/stream'),
      isEmpty,
    );
    expect(
      backend.mediaRequestHeaders(
          'https://doudou.example:444/api/v1/media/$mediaId/stream'),
      isEmpty,
    );
  });

  test('favorite writes use the server media identity', () async {
    final adapter = _FakeAdapter();
    final backend = _makeBackend(adapter, MemoryDoudouTokenStore());
    await backend.getLibrarySongs();

    await backend.setSongFavorite('song-1', true);
    await backend.setSongFavorite('song-1', false);

    final put = adapter.requests.firstWhere(
        (e) => e.method == 'PUT' && e.uri.path == '/api/v1/favorites');
    expect(put.body['media']['backend_id'], backendId);
    expect(put.body['media']['backend_item_id'], 'song-1');
    final delete = adapter.requests.firstWhere((e) => e.method == 'DELETE');
    expect(delete.uri.path, '/api/v1/favorites/$mediaId');
  });

  test('client direct YouTube results can be synchronized as server media',
      () async {
    ResponseBody handler(_RecordedRequest request) {
      if (request.uri.path == '/api/v1/backends') {
        return jsonBody([
          {
            'id': 'yt-backend',
            'name': 'YouTube Music',
            'kind': 'youtube_music',
            'base_url': '',
            'username': null,
            'enabled': true,
            'capabilities': ['catalog.client_direct'],
          }
        ]);
      }
      return _responseFor(request);
    }

    final adapter = _FakeAdapter(handler);
    final backend = _makeBackend(adapter, MemoryDoudouTokenStore());
    Get.put<MusicServices>(_DirectMusicServices());
    addTearDown(() => Get.delete<MusicServices>(force: true));

    final result = await backend.search('direct');
    expect(
        (result['contents'] as List).single['doudouBackendId'], 'yt-backend');

    await backend.setSongFavorite('yt-song', true);

    final put = adapter.requests.firstWhere(
        (e) => e.method == 'PUT' && e.uri.path == '/api/v1/favorites');
    expect(put.body['media']['backend_id'], 'yt-backend');
    expect(put.body['media']['backend_item_id'], 'yt-song');
    expect(put.body['media']['title'], 'Direct result');
  });

  test('claims a fresh server when initial setup is required', () async {
    ResponseBody handler(_RecordedRequest request) {
      if (request.uri.path == '/api/v1/auth/login') {
        return jsonBody({
          'error': {'code': 'unauthorized', 'message': 'Unauthorized'}
        }, 401);
      }
      if (request.uri.path == '/api/v1/setup/status') {
        return jsonBody({'required': true});
      }
      if (request.uri.path == '/api/v1/setup') {
        return jsonBody({
          'token': 'initial-session',
          'expires_at': '2030-01-01T00:00:00Z',
          'user': {
            'id': 'user-1',
            'username': 'alice',
            'role': 'admin',
            'disabled_at': null,
          },
        }, 201);
      }
      if (request.uri.path == '/api/v1/catalog/songs') {
        return jsonBody({'items': [], 'next_cursor': null});
      }
      return ResponseBody.fromString('', 404);
    }

    final adapter = _FakeAdapter(handler);
    final store = MemoryDoudouTokenStore();
    final backend = _makeBackend(adapter, store);

    await backend.getLibrarySongs();

    expect(adapter.requests.map((e) => e.uri.path), contains('/api/v1/setup'));
    expect(await store.read('https://doudou.example:alice'), 'initial-session');
  });

  test('waits for the first login password change before server api use',
      () async {
    ResponseBody handler(_RecordedRequest request) {
      if (request.uri.path == '/api/v1/auth/login') {
        final changingPassword = request.body['password'] == 'correct horse';
        return jsonBody({
          'token': changingPassword ? 'initial-session' : 'fresh-session',
          'expires_at': '2030-01-01T00:00:00Z',
          'user': {
            'id': 'user-1',
            'username': 'alice',
            'role': 'admin',
            'disabled_at': null,
            'password_change_required': changingPassword,
          },
        });
      }
      if (request.uri.path == '/api/v1/auth/password') {
        expect(request.body['current_password'], 'correct horse');
        expect(request.body['new_password'], 'new server password');
        expect(request.headers['authorization'], 'Bearer initial-session');
        return ResponseBody.fromString('', 204);
      }
      if (request.uri.path == '/api/v1/catalog/songs') {
        expect(request.headers['authorization'], 'Bearer fresh-session');
        return jsonBody({
          'items': [mediaPayload()],
          'next_cursor': null,
        });
      }
      return ResponseBody.fromString('', 404);
    }

    final adapter = _FakeAdapter(handler);
    final service = DoudouAuthFlowService(
      clientFactory: (baseUrl, token) => DoudouApiClient(
        baseUrl: baseUrl,
        token: token,
        dio: Dio()..httpClientAdapter = adapter,
      ),
    );
    Get.put<DoudouAuthFlowService>(service);
    addTearDown(() => Get.delete<DoudouAuthFlowService>(force: true));
    final store = MemoryDoudouTokenStore();
    final backend = _makeBackend(adapter, store);
    var savedServerId = 0;
    var savedPassword = '';
    service.onPasswordChanged = (serverId, password) {
      savedServerId = serverId;
      savedPassword = password;
    };

    final songsFuture = backend.getLibrarySongs();
    for (var i = 0;
        i < 100 && service.pendingPasswordChange.value == null;
        i++) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    final pending = service.pendingPasswordChange.value;
    expect(pending, isNotNull);
    expect(pending!.username, 'alice');
    expect(pending.currentPassword, 'correct horse');
    expect(
      adapter.requests.map((e) => e.uri.path),
      isNot(contains('/api/v1/catalog/songs')),
    );

    await service.completePendingPasswordChange('new server password');
    final songs = await songsFuture;

    expect(songs, hasLength(1));
    expect(savedServerId, 42);
    expect(savedPassword, 'new server password');
    expect(await store.read('https://doudou.example:alice'), 'fresh-session');
    final paths = adapter.requests.map((e) => e.uri.path).toList();
    expect(paths.where((path) => path == '/api/v1/auth/login'), hasLength(2));
    expect(
      paths.indexOf('/api/v1/auth/password'),
      lessThan(paths.indexOf('/api/v1/catalog/songs')),
    );
  });

  test('refreshes a revoked session and retries the request once', () async {
    var logins = 0;
    var catalogRequests = 0;
    ResponseBody handler(_RecordedRequest request) {
      final auth = request.headers['authorization'];
      if (request.uri.path == '/api/v1/auth/me') {
        return jsonBody({
          'id': 'user-1',
          'username': 'alice',
          'role': 'user',
          'disabled_at': null,
        });
      }
      if (request.uri.path == '/api/v1/auth/login') {
        logins++;
        return jsonBody({
          'token': 'fresh-session',
          'expires_at': '2030-01-01T00:00:00Z',
          'user': {
            'id': 'user-1',
            'username': 'alice',
            'role': 'user',
            'disabled_at': null,
          },
        });
      }
      if (request.uri.path == '/api/v1/catalog/songs') {
        catalogRequests++;
        if (auth == 'Bearer stale-session') {
          return jsonBody({
            'error': {'code': 'unauthorized', 'message': 'Session expired'}
          }, 401);
        }
        if (auth == 'Bearer fresh-session') {
          return jsonBody({
            'items': [mediaPayload()],
            'next_cursor': null
          });
        }
      }
      return ResponseBody.fromString('', 404);
    }

    final adapter = _FakeAdapter(handler);
    final store = MemoryDoudouTokenStore();
    await store.write('https://doudou.example:alice', 'stale-session');
    final backend = _makeBackend(adapter, store);

    final songs = await backend.getLibrarySongs();

    expect(songs, hasLength(1));
    expect(logins, 1);
    expect(catalogRequests, 2);
    expect(await store.read('https://doudou.example:alice'), 'fresh-session');
  });

  test('album lookups keep the backend namespace and item encoding', () async {
    ResponseBody handler(_RecordedRequest request) {
      if (request.uri.path == '/api/v1/auth/login') {
        return jsonBody({
          'token': 'session-token',
          'expires_at': '2030-01-01T00:00:00Z',
          'user': {
            'id': 'user-1',
            'username': 'alice',
            'role': 'user',
            'disabled_at': null,
          },
        });
      }
      if (request.uri.path.endsWith('/tracks')) {
        return jsonBody([mediaPayload()]);
      }
      return ResponseBody.fromString('', 404);
    }

    final adapter = _FakeAdapter(handler);
    final backend = _makeBackend(adapter, MemoryDoudouTokenStore());

    final result =
        await backend.getPlaylistOrAlbumSongs(albumId: '$backendId:album/1');

    final request = adapter.requests.last;
    expect(request.uri.queryParameters['backend_id'], backendId);
    expect(request.uri.toString(), contains('album%2F1'));
    expect((result['tracks'] as List).single['videoId'], 'song-1');
  });

  test('history and progress reports use server playback endpoints', () async {
    final adapter = _FakeAdapter();
    final backend = _makeBackend(adapter, MemoryDoudouTokenStore());
    final track = (await backend.getLibrarySongs()).single;

    await backend.reportHistory(track, positionMs: 12000);
    await backend.reportProgress(track, positionMs: 15000, durationMs: 201000);

    final history = adapter.requests.firstWhere(
        (e) => e.method == 'POST' && e.uri.path == '/api/v1/playback/history');
    expect(history.body['position_ms'], 12000);
    expect(history.body['device_id'], isNotEmpty);
    expect(history.body['media']['backend_item_id'], 'song-1');
    final progress = adapter.requests.firstWhere(
        (e) => e.method == 'PUT' && e.uri.path == '/api/v1/playback/progress');
    expect(progress.body['position_ms'], 15000);
    expect(progress.body['duration_ms'], 201000);
    expect(progress.body['device_id'], history.body['device_id']);
    expect(progress.body['media']['backend_id'], backendId);
  });

  test('download reports use server media identity and file size', () async {
    final adapter = _FakeAdapter();
    final backend = _makeBackend(adapter, MemoryDoudouTokenStore());
    final track = (await backend.getLibrarySongs()).single;

    await backend.reportDownload(track, state: 'complete', fileSize: 12345);

    final request = adapter.requests.firstWhere(
        (e) => e.method == 'PUT' && e.uri.path == '/api/v1/downloads');
    expect(request.body['state'], 'complete');
    expect(request.body['file_size'], 12345);
    expect(request.body['media']['backend_id'], backendId);
    expect(request.body['media']['backend_item_id'], 'song-1');
    expect(request.body['media'].containsKey('stream_url'), isFalse);
  });

  test('history loads through the server media identity', () async {
    final adapter = _FakeAdapter();
    final backend = _makeBackend(adapter, MemoryDoudouTokenStore());

    final history = await backend.getHistorySongs();

    expect(history, hasLength(1));
    expect(history.single['videoId'], 'song-1');
    expect(history.single['doudouMediaId'], mediaId);
    expect(history.single['url'],
        'https://doudou.example/api/v1/media/$mediaId/stream');
  });

  test('loads the per-device queue as playable track metadata', () async {
    final adapter = _FakeAdapter();
    final backend = _makeBackend(adapter, MemoryDoudouTokenStore());

    final queue = await backend.loadQueue();

    expect(queue, isNotNull);
    expect(queue!['currentIndex'], 1);
    expect(queue['positionMs'], 4321);
    final tracks = queue['tracks'] as List;
    expect(tracks, hasLength(1));
    expect(tracks.single['videoId'], 'song-1');
    expect(tracks.single['doudouMediaId'], mediaId);
    expect(
      tracks.single['url'],
      'https://doudou.example/api/v1/media/$mediaId/stream',
    );
  });

  test('queue sync survives cached serialized track identity', () async {
    final firstAdapter = _FakeAdapter();
    final firstStore = MemoryDoudouTokenStore();
    final first = _makeBackend(firstAdapter, firstStore);
    final track = (await first.getLibrarySongs()).single;

    final secondAdapter = _FakeAdapter();
    final second = _makeBackend(secondAdapter, firstStore);
    await second.syncQueue([track], currentIndex: 0, positionMs: 1234);

    final queueRequest = secondAdapter.requests.firstWhere(
      (e) =>
          e.method == 'PUT' && e.uri.path.startsWith('/api/v1/playback/queue/'),
    );
    final sent = queueRequest.body['media'] as List;
    expect(sent, hasLength(1));
    expect(sent.single['backend_id'], backendId);
    expect(sent.single['backend_item_id'], 'song-1');
    expect(queueRequest.body['current_index'], 0);
    expect(queueRequest.body['position_ms'], 1234);
  });
  test('playlist removals use the server media identity', () async {
    final adapter = _FakeAdapter();
    final backend = _makeBackend(adapter, MemoryDoudouTokenStore());
    await backend.getLibrarySongs();

    final removed = await backend.removeFromPlaylist('playlist-1', ['song-1']);

    expect(removed, isTrue);
    final delete = adapter.requests.lastWhere((e) => e.method == 'DELETE');
    expect(delete.uri.path, '/api/v1/playlists/playlist-1/items/$mediaId');
  });

  group('verifyDoudouServerCredentials', () {
    test('passes when the server accepts the credentials', () async {
      final adapter = _FakeAdapter();
      await verifyDoudouServerCredentials(
        baseUrl: 'https://doudou.example',
        username: 'alice',
        password: 'correct horse',
        client: _verifyClient(adapter),
      );
      final login = adapter.requests
          .firstWhere((e) => e.uri.path == '/api/v1/auth/login');
      expect(login.body['username'], 'alice');
      expect(login.body['password'], 'correct horse');
    });

    test('throws when a set up server rejects the credentials', () async {
      final adapter = _FakeAdapter((request) {
        if (request.uri.path == '/api/v1/auth/login') return _unauthorized();
        if (request.uri.path == '/api/v1/setup/status') {
          return jsonBody({'required': false});
        }
        return ResponseBody.fromString('', 204);
      });
      expect(
        () => verifyDoudouServerCredentials(
          baseUrl: 'https://doudou.example',
          username: 'alice',
          password: 'wrong',
          client: _verifyClient(adapter),
        ),
        throwsA(isA<DoudouApiException>()
            .having((e) => e.statusCode, 'statusCode', 401)),
      );
      expect(
        adapter.requests.where((e) => e.uri.path == '/api/v1/setup'),
        isEmpty,
      );
    });

    test('falls back to first run setup when the server has no owner',
        () async {
      final adapter = _FakeAdapter((request) {
        if (request.uri.path == '/api/v1/auth/login') return _unauthorized();
        if (request.uri.path == '/api/v1/setup/status') {
          return jsonBody({'required': true});
        }
        if (request.uri.path == '/api/v1/setup') {
          return jsonBody({
            'token': 'session-token',
            'expires_at': '2030-01-01T00:00:00Z',
            'user': {
              'id': 'user-1',
              'username': 'alice',
              'role': 'admin',
              'disabled_at': null,
            },
          });
        }
        return ResponseBody.fromString('', 204);
      });
      await verifyDoudouServerCredentials(
        baseUrl: 'https://doudou.example',
        username: 'alice',
        password: 'new password',
        client: _verifyClient(adapter),
      );
      final setup = adapter.requests
          .firstWhere((e) => e.uri.path == '/api/v1/setup');
      expect(setup.body['username'], 'alice');
      expect(setup.body['password'], 'new password');
    });
  });
}

