import 'dart:io';

import 'package:doudou/models/server.dart';
import 'package:doudou/services/backend/doudou_server_backend.dart';
import 'package:doudou/services/backend/music_backend.dart';
import 'package:doudou/services/doudou_api/models.dart';
import 'package:doudou/services/doudou_api/token_store.dart';
import 'package:doudou/services/doudou_api/version_compatibility.dart';
import 'package:doudou/ui/screens/Settings/settings_screen_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

class _MetaBackend extends DoudouServerBackend {
  _MetaBackend(super.server, this.meta)
      : super(tokenStore: MemoryDoudouTokenStore());

  final ServerMeta meta;

  @override
  Future<ServerMeta> serverMeta() async => meta;
}

class _MetaSettings extends SettingsScreenController {
  _MetaSettings(this.backend);

  final MusicBackend backend;

  @override
  // ignore: must_call_super
  void onInit() {}

  @override
  MusicBackend backendForServer(SettingsServer server) => backend;
}

class _ServerSettings extends SettingsScreenController {
  @override
  // ignore: must_call_super
  void onInit() {}
}

void main() {
  late Directory hiveDir;

  setUp(() async {
    hiveDir = await Directory.systemTemp.createTemp('doudou_meta_settings_');
    Hive.init(hiveDir.path);
    await Hive.openBox('AppPrefs');
  });

  tearDown(() async {
    await Hive.close();
    await hiveDir.delete(recursive: true);
  });

  test('loads compatibility security and update metadata for the active server',
      () async {
    final server = SettingsServer(
      id: 7,
      name: 'Doudou',
      type: ServerType.doudou,
      serverUrl: 'https://server.example',
      username: 'alice',
      password: 'correct horse',
    );
    final meta = ServerMeta(
      serverVersion: '0.0.1',
      apiVersion: '1.0.0',
      minimumClientVersion: '0.0.0',
      capabilities: const [],
      setupRequired: false,
      securityWarnings: const ['plain_http_public_url'],
      updateCapable: true,
      rollbackAvailable: true,
      latestVersion: '0.0.2',
      updateAvailable: true,
    );
    final settings = _MetaSettings(_MetaBackend(server, meta));
    settings.servers.add(server);

    settings.setActiveServer(server.id);
    await pumpEventQueue();

    expect(settings.doudouServerCompatibility.value,
        ServerCompatibility.serverNewer);
    expect(settings.doudouServerSecurityWarnings, ['plain_http_public_url']);
    expect(settings.doudouServerUpdateAvailable.value, isTrue);
    expect(settings.doudouServerLatestVersion.value, '0.0.2');
  });

  test('clears server metadata when leaving a Doudou server', () async {
    final doudou = SettingsServer(
      id: 7,
      name: 'Doudou',
      type: ServerType.doudou,
      serverUrl: 'https://server.example',
    );
    final youtube = SettingsServer(
      id: 8,
      name: 'YouTube Music',
      type: ServerType.youtubeMusic,
    );
    final meta = ServerMeta(
      serverVersion: '0.0.0',
      apiVersion: '1.0.0',
      minimumClientVersion: '0.0.0',
      capabilities: const [],
      setupRequired: false,
      securityWarnings: const [],
      updateCapable: false,
      rollbackAvailable: false,
      updateAvailable: false,
    );
    final settings = _MetaSettings(_MetaBackend(doudou, meta));
    settings.servers.addAll([doudou, youtube]);
    settings.setActiveServer(doudou.id);
    await pumpEventQueue();
    expect(settings.doudouServerCompatibility.value,
        ServerCompatibility.compatible);

    settings.setActiveServer(youtube.id);
    await pumpEventQueue();

    expect(settings.doudouServerCompatibility.value, isNull);
    expect(settings.doudouServerSecurityWarnings, isEmpty);
    expect(settings.doudouServerUpdateAvailable.value, isFalse);
  });

  test('updating server credentials replaces the cached backend', () {
    final settings = _ServerSettings();
    final server = SettingsServer(
      id: 9,
      name: 'Doudou',
      type: ServerType.doudou,
      serverUrl: 'https://server.example',
      username: 'alice',
      password: 'password',
    );
    settings.servers.add(server);
    final before = settings.backendForServer(server);

    settings.updateServer(server.id, password: 'new server password');
    final updated = settings.servers.singleWhere((e) => e.id == server.id);
    final after = settings.backendForServer(updated);

    expect(updated.password, 'new server password');
    expect(after, isNot(same(before)));
  });
}
