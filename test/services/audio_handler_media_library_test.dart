import 'dart:io';

import 'package:doudou/models/server.dart';
import 'package:doudou/services/audio_handler.dart';
import 'package:doudou/services/backend/noop_backend.dart';
import 'package:doudou/services/library_sync_service.dart';
import 'package:doudou/ui/screens/Settings/settings_screen_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';

import '../fakes.dart';

class _MediaLibraryBackend extends NoOpBackend {
  @override
  Future<List<Map<String, dynamic>>> getFavoriteSongs() async {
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
  Future<List<Map<String, dynamic>>> getHistorySongs() async {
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
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir =
        await Directory.systemTemp.createTemp('doudou_media_library_test_');
    Hive.init(tempDir.path);
    await Hive.openBox('AppPrefs');
    Get.testMode = true;
  });

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  setUp(() async {
    await Hive.box('AppPrefs').clear();
    final settings = FakeSettingsScreenController();
    settings.serverType = ServerType.doudou;
    settings.backend = _MediaLibraryBackend();
    Get.put<SettingsScreenController>(settings);
    Get.put<LibrarySyncService>(FakeLibrarySyncService());
  });

  tearDown(() {
    Get.reset();
  });

  test('favorites browsing uses server state instead of the legacy Hive box',
      () async {
    final localBox = await Hive.openBox('LIBFAV');
    await localBox.clear();
    await localBox.put('stale-local', {
      'videoId': 'stale-local',
      'title': 'Stale local',
    });

    final songs = await MediaLibrary().getByRootId('LIBFAV');

    expect(songs.map((song) => song.id), ['server-favorite']);
    expect(songs.single.extras?['libraryId'], 'LIBFAV');
  });

  test('recently played browsing uses server history', () async {
    final localBox = await Hive.openBox('LIBRP');
    await localBox.clear();
    await localBox.put('stale-local', {
      'videoId': 'stale-local',
      'title': 'Stale local',
    });

    final songs = await MediaLibrary().getByRootId('LIBRP');

    expect(songs.map((song) => song.id), ['server-history']);
    expect(songs.single.extras?['libraryId'], 'LIBRP');
  });
}
