import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';

import '/models/media_item_builder.dart';
import '/models/server.dart';
import '/services/library_sync_service.dart';
import '/ui/screens/Settings/settings_screen_controller.dart';
import '/utils/helper.dart';
import '/utils/server_storage.dart';

enum LibraryActivityCollection {
  favorites('LIBFAV'),
  history('LIBRP');

  const LibraryActivityCollection(this.playlistId);

  final String playlistId;
}

bool serverOwnsLibraryFavorites(SettingsScreenController settings) {
  final server = settings.activeServer;
  return server != null && server.type != ServerType.youtubeMusic;
}

bool serverOwnsLibraryHistory(SettingsScreenController settings) {
  return settings.activeServer?.type == ServerType.doudou;
}

List<MediaItem> mediaItemsFromRaw(Iterable<dynamic> raw) {
  return raw
      .whereType<Map>()
      .map(
          (item) => MediaItemBuilder.fromJson(Map<dynamic, dynamic>.from(item)))
      .where((item) => item.id.isNotEmpty || item.title.isNotEmpty)
      .toList();
}

Future<String?> recordLibraryHistory(MediaItem mediaItem) async {
  final settings = Get.find<SettingsScreenController>();
  final trackJson = MediaItemBuilder.toJson(mediaItem);
  if (settings.activeServer?.type == ServerType.doudou) {
    unawaited(settings.currentBackend.reportHistory(trackJson).catchError(
        (Object e) => printWarning(
            '[RECOVERABLE][opId=libraryActivity.recordHistory] $e')));
    return null;
  }

  final box = await Hive.openBox(recentlyPlayedBoxName(currentServerId()));
  String? removedSongId;
  if (box.keys.length >= 30) {
    removedSongId = box.getAt(0)['videoId'];
    await box.deleteAt(0);
  }
  final valuesCopy = box.values.toList();
  for (int i = valuesCopy.length - 1; i >= 0; i--) {
    if (valuesCopy[i]['videoId'] == mediaItem.id) {
      await box.deleteAt(i);
    }
  }
  await box.add(trackJson);
  return removedSongId;
}

Future<List<MediaItem>> loadLibraryActivitySongs(
  LibraryActivityCollection collection,
) async {
  final settings = Get.find<SettingsScreenController>();
  final serverId = currentServerId();

  final serverOwnsCollection = collection == LibraryActivityCollection.favorites
      ? serverOwnsLibraryFavorites(settings)
      : serverOwnsLibraryHistory(settings);
  if (!serverOwnsCollection) {
    try {
      final boxName = collection == LibraryActivityCollection.favorites
          ? libFavBoxName(serverId)
          : recentlyPlayedBoxName(serverId);
      final box = await Hive.openBox(boxName);
      final songs = mediaItemsFromRaw(box.values);
      return collection == LibraryActivityCollection.history
          ? songs.reversed.toList()
          : songs;
    } catch (e, st) {
      printWarning(
          '[RECOVERABLE][opId=libraryActivity.local] Failed to read ${collection.playlistId}: $e\n$st');
      return const [];
    }
  }

  try {
    final raw = collection == LibraryActivityCollection.favorites
        ? await settings.currentBackend.getFavoriteSongs()
        : await settings.currentBackend.getHistorySongs();
    final songs = mediaItemsFromRaw(raw);
    if (Get.isRegistered<LibrarySyncService>()) {
      try {
        await Get.find<LibrarySyncService>().cachePlaylistSongs(
          serverId,
          collection.playlistId,
          songs,
        );
      } catch (e, st) {
        printWarning(
            '[RECOVERABLE][opId=libraryActivity.cache] Failed to cache ${collection.playlistId}: $e\n$st');
      }
    }
    return songs;
  } catch (e, st) {
    printWarning(
        '[RECOVERABLE][opId=libraryActivity.remote] Failed to load ${collection.playlistId}: $e\n$st');
    if (Get.isRegistered<LibrarySyncService>()) {
      final cached = await Get.find<LibrarySyncService>()
          .getCachedPlaylistSongs(serverId, collection.playlistId);
      if (cached != null) return cached;
    }
    return const [];
  }
}
