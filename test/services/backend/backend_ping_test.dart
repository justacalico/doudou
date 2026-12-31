import 'dart:convert';
import 'dart:io';

import 'package:doudou/models/server.dart';
import 'package:doudou/services/backend/doudou_server_backend.dart';
import 'package:doudou/services/backend/jellyfin_backend.dart';
import 'package:doudou/services/backend/plex_backend.dart';
import 'package:doudou/services/backend/subsonic_backend.dart';
import 'package:doudou/services/doudou_api/doudou_api_client.dart';
import 'package:doudou/services/doudou_api/token_store.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemoryTokenStore implements DoudouTokenStore {
  @override
  Future<void> delete(String key) async {}

  @override
  Future<String?> read(String key) async => null;

  @override
  Future<void> write(String key, String token) async {}
}

void main() {
  late HttpServer server;
  late String baseUrl;
  int statusForRequest = 200;
  final requestedPaths = <String>[];

  setUp(() async {
    requestedPaths.clear();
    statusForRequest = 200;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    baseUrl = 'http://${server.address.address}:${server.port}';
    server.listen((request) {
      requestedPaths.add(request.uri.path);
      request.response.statusCode = statusForRequest;
      if (request.uri.path.startsWith('/rest/ping')) {
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode({
          'subsonic-response': {'status': 'ok', 'version': '1.16.1'},
        }));
      } else if (request.uri.path == '/api/v1/meta') {
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode({
          'version': '0.1.0',
          'min_client_version': '0.0.0',
          'setup_required': false,
        }));
      }
      request.response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
  });

  SettingsServer settingsServer(ServerType type) => SettingsServer(
        id: 1,
        name: 'test',
        type: type,
        serverUrl: baseUrl,
        username: 'user',
        password: 'token',
      );

  group('SubsonicBackend.ping', () {
    test('true when the server responds ok', () async {
      final backend = SubsonicBackend(settingsServer(ServerType.subsonic));
      expect(await backend.ping(), isTrue);
      expect(requestedPaths, ['/rest/ping.view']);
    });

    test('false when the server errors', () async {
      statusForRequest = 500;
      final backend = SubsonicBackend(settingsServer(ServerType.subsonic));
      expect(await backend.ping(), isFalse);
    });

    test('false when the server is not listening', () async {
      final backend = SubsonicBackend(SettingsServer(
        id: 1,
        name: 'test',
        type: ServerType.subsonic,
        serverUrl: 'http://127.0.0.1:1',
        username: 'user',
        password: 'token',
      ));
      expect(await backend.ping(), isFalse);
    });
  });

  group('JellyfinBackend.ping', () {
    test('true when the public info endpoint responds', () async {
      final backend = JellyfinBackend(settingsServer(ServerType.jellyfin));
      expect(await backend.ping(), isTrue);
      expect(requestedPaths, ['/System/Info/Public']);
    });

    test('false when the server errors', () async {
      statusForRequest = 500;
      final backend = JellyfinBackend(settingsServer(ServerType.jellyfin));
      expect(await backend.ping(), isFalse);
    });
  });

  group('PlexBackend.ping', () {
    test('true when the identity endpoint responds', () async {
      final backend = PlexBackend(settingsServer(ServerType.plex));
      expect(await backend.ping(), isTrue);
      expect(requestedPaths, ['/identity']);
    });

    test('false when the server errors', () async {
      statusForRequest = 500;
      final backend = PlexBackend(settingsServer(ServerType.plex));
      expect(await backend.ping(), isFalse);
    });
  });

  group('DoudouServerBackend.ping', () {
    test('true when meta responds', () async {
      final backend = DoudouServerBackend(
        settingsServer(ServerType.doudou),
        client: DoudouApiClient(baseUrl: baseUrl),
        tokenStore: _MemoryTokenStore(),
      );
      expect(await backend.ping(), isTrue);
      expect(requestedPaths, ['/api/v1/meta']);
    });

    test('false when the server errors', () async {
      statusForRequest = 500;
      final backend = DoudouServerBackend(
        settingsServer(ServerType.doudou),
        client: DoudouApiClient(baseUrl: baseUrl),
        tokenStore: _MemoryTokenStore(),
      );
      expect(await backend.ping(), isFalse);
    });
  });
}
