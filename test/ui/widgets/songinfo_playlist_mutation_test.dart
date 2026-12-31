import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:doudou/models/playlist.dart';
import 'package:doudou/models/server.dart';
import 'package:doudou/services/backend/noop_backend.dart';
import 'package:doudou/ui/screens/Settings/settings_screen_controller.dart';
import 'package:doudou/ui/widgets/songinfo_bottom_sheet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';

import '../../fakes.dart';

class _PlaylistMutationBackend extends NoOpBackend {
  final removals = <List<String>>[];
  final favoriteWrites = <List<Object?>>[];

  @override
  Future<List<Map<String, dynamic>>> getFavoriteSongs() async => [];

  @override
  Future<void> setSongFavorite(String songId, bool favorite) async {
    favoriteWrites.add([songId, favorite]);
  }

  @override
  Future<bool> removeFromPlaylist(
      String playlistId, List<String> songIds) async {
    removals.add([playlistId, ...songIds]);
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('songinfo_mutation_test_');
    Hive.init(tempDir.path);
    await Hive.openBox('AppPrefs');
    await Hive.openBox('SongDownloads');
    Get.testMode = true;
  });

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  tearDown(() {
    Get.reset();
  });

  test('mutable server playlists use backend removal instead of Hive',
      () async {
    final backend = _PlaylistMutationBackend();
    final settings = FakeSettingsScreenController();
    settings.serverType = ServerType.doudou;
    settings.backend = backend;
    Get.put<SettingsScreenController>(settings);

    const song = MediaItem(
      id: 'song-1',
      title: 'Song',
      extras: {'url': 'https://example.com/song.mp3'},
    );
    final playlist = Playlist(
      title: 'Server playlist',
      playlistId: 'server-playlist',
      thumbnailUrl: '',
      isCloudPlaylist: true,
      isMutable: true,
    );
    final controller = SongInfoController(song, false);
    await pumpEventQueue(times: 10);

    await controller.removeSongFromPlaylist(song, playlist);

    expect(backend.removals, [
      ['server-playlist', 'song-1']
    ]);
    expect(await Hive.boxExists('server-playlist'), isFalse);
  });

  test('only mutable, local, or piped playlists expose item removal', () {
    final cloud =
        Playlist(title: 'Cloud', playlistId: 'cloud', thumbnailUrl: '');
    final mutable = Playlist(
        title: 'Mutable',
        playlistId: 'mutable',
        thumbnailUrl: '',
        isMutable: true);
    final local = Playlist(
        title: 'Local',
        playlistId: 'local',
        thumbnailUrl: '',
        isCloudPlaylist: false);

    expect(cloud.supportsItemRemoval, isFalse);
    expect(mutable.supportsItemRemoval, isTrue);
    expect(local.supportsItemRemoval, isTrue);
  });
  test('removing a server favorite writes the favorite resource', () async {
    final backend = _PlaylistMutationBackend();
    final settings = FakeSettingsScreenController();
    settings.serverType = ServerType.doudou;
    settings.backend = backend;
    Get.put<SettingsScreenController>(settings);

    const song = MediaItem(
      id: 'favorite-song',
      title: 'Favorite song',
      extras: {'url': 'https://example.com/song.mp3'},
    );
    final playlist = Playlist(
      title: 'Favorites',
      playlistId: 'LIBFAV',
      thumbnailUrl: '',
      isCloudPlaylist: false,
    );
    final controller = SongInfoController(song, false);
    await pumpEventQueue(times: 10);

    await controller.removeSongFromPlaylist(song, playlist);

    expect(backend.favoriteWrites, [
      ['favorite-song', false]
    ]);
    expect(backend.removals, isEmpty);
  });
}
