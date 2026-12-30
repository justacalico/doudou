import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:doudou/models/server.dart';
import 'package:doudou/services/backend/noop_backend.dart';
import 'package:doudou/services/library_activity.dart';
import 'package:doudou/services/library_sync_service.dart';
import 'package:doudou/ui/screens/Settings/settings_screen_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';

import '../fakes.dart';

class _ActivityBackend extends NoOpBackend {
  bool fail = false;
  int favoriteCalls = 0;
  int historyCalls = 0;
  final reportedHistory = <Map<String, dynamic>>[];

  @override
  Future<List<Map<String, dynamic>>> getFavoriteSongs() async {
    favoriteCalls++;
    if (fail) throw StateError('server offline');
    return [
      {
        'videoId': 'server-favorite',
        'title': 'Server favorite',
        'artists': [
          {'name': 'Artist'}
        ],
      }
    ];
  }

  @override
  Future<void> reportHistory(Map<String, dynamic> track,
      {int? positionMs, String? deviceId}) async {
    reportedHistory.add(track);
  }

  @override
  Future<List<Map<String, dynamic>>> getHistorySongs() async {
    historyCalls++;
    if (fail) throw StateError('server offline');
    return [
      {
        'videoId': 'server-history',
        'title': 'Server history',
        'artists': [
          {'name': 'Artist'}
        ],
      }
    ];
  }
}

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('library_activity_test_');
    Hive.init(tempDir.path);
  });

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  setUp(() async {
    await Hive.openBox('AppPrefs');
    Get.testMode = true;
    Get.put<LibrarySyncService>(FakeLibrarySyncService());
  });

  tearDown(() {
    Get.reset();
  });

  test('server-backed favorites come from the backend instead of Hive',
      () async {
    final settings = FakeSettingsScreenController();
    final backend = _ActivityBackend();
    settings.serverType = ServerType.doudou;
    settings.backend = backend;
    Get.put<SettingsScreenController>(settings);

    final localBox = await Hive.openBox('LIBFAV');
    await localBox.clear();
    await localBox.put('stale-local', {
      'videoId': 'stale-local',
      'title': 'Stale local',
    });

    final songs =
        await loadLibraryActivitySongs(LibraryActivityCollection.favorites);

    expect(backend.favoriteCalls, 1);
    expect(songs.map((song) => song.id), ['server-favorite']);
  });

  test('server-backed history uses cached server state when offline', () async {
    final settings = FakeSettingsScreenController();
    final backend = _ActivityBackend()..fail = true;
    settings.serverType = ServerType.doudou;
    settings.backend = backend;
    Get.put<SettingsScreenController>(settings);

    final sync = Get.find<LibrarySyncService>();
    await sync.cachePlaylistSongs(0, 'LIBRP', const [
      MediaItem(
          id: 'cached-history', title: 'Cached history', extras: const {}),
    ]);

    final songs =
        await loadLibraryActivitySongs(LibraryActivityCollection.history);

    expect(backend.historyCalls, 1);
    expect(songs.map((song) => song.id), ['cached-history']);
  });

  test('direct YouTube music still reads its local activity boxes', () async {
    final settings = FakeSettingsScreenController();
    final backend = _ActivityBackend();
    settings.serverType = ServerType.youtubeMusic;
    settings.backend = backend;
    Get.put<SettingsScreenController>(settings);

    final localBox = await Hive.openBox('LIBFAV');
    await localBox.clear();
    await localBox.put('local-favorite', {
      'videoId': 'local-favorite',
      'title': 'Local favorite',
    });

    final songs =
        await loadLibraryActivitySongs(LibraryActivityCollection.favorites);

    expect(backend.favoriteCalls, 0);
    expect(songs.map((song) => song.id), ['local-favorite']);
  });
  test('recording history on a Doudou server does not write Hive', () async {
    final settings = FakeSettingsScreenController();
    final backend = _ActivityBackend();
    settings.serverType = ServerType.doudou;
    settings.backend = backend;
    Get.put<SettingsScreenController>(settings);

    final localBox = await Hive.openBox('LIBRP');
    await localBox.clear();
    const song = MediaItem(
      id: 'played-song',
      title: 'Played song',
      extras: {'url': 'https://example.com/song.mp3'},
    );

    await recordLibraryHistory(song);
    await pumpEventQueue(times: 10);

    expect(backend.reportedHistory.map((track) => track['videoId']),
        ['played-song']);
    expect(localBox.values, isEmpty);
  });

  test('recording history for direct YouTube music keeps local history',
      () async {
    final settings = FakeSettingsScreenController();
    settings.serverType = ServerType.youtubeMusic;
    settings.backend = _ActivityBackend();
    Get.put<SettingsScreenController>(settings);

    final localBox = await Hive.openBox('LIBRP');
    await localBox.clear();
    const song = MediaItem(
      id: 'local-played-song',
      title: 'Local played song',
      extras: {'url': 'https://example.com/song.mp3'},
    );

    await recordLibraryHistory(song);

    expect(localBox.values.map((track) => track['videoId']),
        ['local-played-song']);
  });
  test('non-Doudou server history remains local when the backend has none',
      () async {
    final settings = FakeSettingsScreenController();
    settings.serverType = ServerType.subsonic;
    settings.backend = _ActivityBackend();
    Get.put<SettingsScreenController>(settings);

    final localBox = await Hive.openBox('LIBRP');
    await localBox.clear();
    await localBox.add({
      'videoId': 'local-history',
      'title': 'Local history',
    });

    final songs =
        await loadLibraryActivitySongs(LibraryActivityCollection.history);

    expect(songs.map((song) => song.id), ['local-history']);
  });
}
