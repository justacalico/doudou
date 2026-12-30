import 'dart:io';

import 'package:doudou/models/album.dart';
import 'package:doudou/models/artist.dart';
import 'package:doudou/models/media_item_builder.dart';
import 'package:doudou/models/playlist.dart';
import 'package:doudou/utils/server_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

import '../fakes.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('doudou-offline-cache');
    Hive.init(tempDir.path);
  });

  tearDown(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  test('cached library sections are readable without contacting a backend',
      () async {
    final service = FakeLibrarySyncService();
    final songBox = await Hive.openBox(librarySongsCacheBoxName(1));
    await songBox.add({
      'videoId': 'song-1',
      'title': 'Cached song',
      'artists': [
        {'name': 'Artist'}
      ],
    });
    await songBox.add('corrupt');
    final playlistBox = await Hive.openBox(libraryPlaylistsCacheBoxName(1));
    await playlistBox.add(Playlist(
      title: 'Cached playlist',
      playlistId: 'playlist-1',
      thumbnailUrl: '',
      description: '',
    ).toJson());
    final albumBox = await Hive.openBox(libraryAlbumsCacheBoxName(1));
    await albumBox.add(Album(
      title: 'Cached album',
      browseId: 'album-1',
      artists: const [],
      thumbnailUrl: '',
      description: '',
    ).toJson());
    final artistBox = await Hive.openBox(libraryArtistsCacheBoxName(1));
    await artistBox.add(Artist(
      name: 'Cached artist',
      browseId: 'artist-1',
      thumbnailUrl: '',
    ).toJson());

    final songs = await service.getCachedSongs(1);
    final playlists = await service.getCachedPlaylists(1);
    final albums = await service.getCachedAlbums(1);
    final artists = await service.getCachedArtists(1);

    expect(songs.single.id, 'song-1');
    expect(MediaItemBuilder.toJson(songs.single)['title'], 'Cached song');
    expect(playlists.single.playlistId, 'playlist-1');
    expect(albums.single.browseId, 'album-1');
    expect(artists.single.browseId, 'artist-1');
  });

  test('cached playlist songs round trip without contacting a backend',
      () async {
    final service = FakeLibrarySyncService();
    final song = MediaItemBuilder.fromJson({
      'videoId': 'playlist-song-1',
      'title': 'Playlist song',
      'artists': [
        {'name': 'Artist'}
      ],
    });

    expect(await service.getCachedPlaylistSongs(1, 'playlist-1'), isNull);

    await service.cachePlaylistSongs(1, 'playlist-1', [song]);

    final cached = await service.getCachedPlaylistSongs(1, 'playlist-1');
    expect(cached, isNotNull);
    expect(cached!.single.id, 'playlist-song-1');
    expect(cached.single.title, 'Playlist song');
  });
}
