import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';

import '/models/album.dart';
import '/models/artist.dart';
import '/models/media_item_builder.dart';
import '/models/playlist.dart';
import '/models/server.dart';
import '/services/backend/doudou_server_backend.dart';
import '/services/doudou_api/models.dart';
import '/ui/screens/Settings/settings_screen_controller.dart';
import '/utils/helper.dart';
import '/utils/server_storage.dart';

enum LibraryKind { songs, playlists, albums, artists }

Duration doudouEventsReconnectDelay(int attempt) {
  final shift = attempt.clamp(1, 6) - 1;
  return Duration(seconds: 5 << shift);
}

Duration librarySyncFailureRetryDelay(int consecutiveFailures) {
  final shift = consecutiveFailures.clamp(1, 3) - 1;
  return Duration(seconds: 15 << shift);
}

Set<LibraryKind> libraryKindsForServerEvent(String eventName) {
  switch (eventName) {
    case 'favorites':
      return {LibraryKind.songs};
    case 'playlists':
      return {LibraryKind.playlists};
    case 'library':
    case 'backends':
    case 'server_settings':
    case 'resync':
      return LibraryKind.values.toSet();
    default:
      return {};
  }
}

class LibrarySyncService extends GetxService {
  static const Duration _syncInterval = Duration(minutes: 30);

  // Backward-compatible aggregate fields.
  final syncVersion = 0.obs;
  final isSyncing = false.obs;
  final lastSyncTimeMs = RxnInt();
  final lastError = ''.obs;

  // Per-library sync state.
  final syncVersionByKind = <LibraryKind, int>{}.obs;
  final isSyncingByKind = <LibraryKind, bool>{}.obs;
  final lastSuccessMsByKind = <LibraryKind, int?>{}.obs;
  final lastErrorByKind = <LibraryKind, String>{}.obs;

  Timer? _timer;
  Timer? _eventsReconnectTimer;
  StreamSubscription<DoudouServerEvent>? _eventsSub;
  int _eventsGeneration = 0;
  int _eventsReconnectAttempts = 0;
  final _syncInProgressByKind = <LibraryKind, bool>{};
  final _consecutiveFailuresByKind = <LibraryKind, int>{};
  final _lastFailureMsByKind = <LibraryKind, int>{};
  late final Worker _activeServerWorker;

  @override
  void onInit() {
    super.onInit();
    _initMaps();
    _activeServerWorker = ever(
      Get.find<SettingsScreenController>().activeServerId,
      (_) {
        _loadCurrentServerSyncMeta();
        maybeSyncIfStale();
        restartDoudouEventStream();
      },
    );
    _loadCurrentServerSyncMeta();
    _startPeriodicSync();
    restartDoudouEventStream();
  }

  @override
  void onClose() {
    _timer?.cancel();
    _eventsReconnectTimer?.cancel();
    unawaited(_eventsSub?.cancel());
    _activeServerWorker.dispose();
    super.onClose();
  }

  void _initMaps() {
    for (final kind in LibraryKind.values) {
      syncVersionByKind[kind] = 0;
      isSyncingByKind[kind] = false;
      lastSuccessMsByKind[kind] = null;
      lastErrorByKind[kind] = '';
      _syncInProgressByKind[kind] = false;
    }
  }

  void restartDoudouEventStream() {
    final generation = ++_eventsGeneration;
    _eventsReconnectTimer?.cancel();
    unawaited(_eventsSub?.cancel());
    _eventsSub = null;
    final settings = Get.find<SettingsScreenController>();
    final server = settings.activeServer;
    if (server == null || server.type != ServerType.doudou) return;
    final backend = settings.backendForServer(server);
    if (backend is! DoudouServerBackend) return;
    unawaited(() async {
      final metaBox = await _openMetaBox(server.id);
      final since = metaBox.get('doudouEventsSince');
      final stream = backend.events(since: since is int ? since : 0);
      if (generation != _eventsGeneration) return;
      _eventsSub = stream.listen(
        (event) => unawaited(_handleDoudouEvent(server.id, event)),
        onError: (Object e) {
          if (generation != _eventsGeneration) return;
          if (_eventsReconnectAttempts == 0) {
            printWarning(
                '[RECOVERABLE][opId=librarySync.doudouEvents] Doudou event stream failed: $e');
          }
          _scheduleDoudouEventReconnect(generation);
        },
        onDone: () {
          if (generation != _eventsGeneration) return;
          _scheduleDoudouEventReconnect(generation);
        },
        cancelOnError: true,
      );
    }());
  }

  void _scheduleDoudouEventReconnect(int generation) {
    if (generation != _eventsGeneration) return;
    if (Get.find<SettingsScreenController>().activeServer?.type !=
        ServerType.doudou) {
      return;
    }
    _eventsReconnectTimer?.cancel();
    _eventsReconnectAttempts++;
    final delay = doudouEventsReconnectDelay(_eventsReconnectAttempts);
    _eventsReconnectTimer = Timer(delay, restartDoudouEventStream);
  }

  Future<void> _handleDoudouEvent(int serverId, DoudouServerEvent event) async {
    if (Get.find<SettingsScreenController>().activeServer?.id != serverId) {
      return;
    }
    final revision = int.tryParse(event.id ?? '') ?? event.revision;
    if (revision != null) {
      final metaBox = await _openMetaBox(serverId);
      await metaBox.put('doudouEventsSince', revision);
    }
    if (event.name == 'ready') {
      _eventsReconnectAttempts = 0;
      unawaited(maybeSyncAllIfStale());
      return;
    }
    for (final kind in libraryKindsForServerEvent(event.name)) {
      unawaited(syncKind(kind, force: true));
    }
  }

  Future<void> onAppResumed() async {
    await maybeSyncIfStale();
  }

  // Compatibility: sync all libraries if stale.
  Future<void> maybeSyncIfStale() async {
    await maybeSyncAllIfStale();
  }

  Future<void> maybeSyncAllIfStale() async {
    final settings = Get.find<SettingsScreenController>();
    final server = settings.activeServer;
    if (server == null || server.type == ServerType.youtubeMusic) return;

    await Future.wait(
      LibraryKind.values.map(maybeSyncKindIfStale),
    );
  }

  Future<void> maybeSyncKindIfStale(LibraryKind kind) async {
    final settings = Get.find<SettingsScreenController>();
    final server = settings.activeServer;
    if (server == null || server.type == ServerType.youtubeMusic) return;

    final metaBox = await _openMetaBox(server.id);
    final key = _metaKey(kind, 'lastSuccessMs');
    final lastSuccessMs = metaBox.get(key);
    if (lastSuccessMs is! int) {
      await syncKind(kind, force: true);
      return;
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    final age = now - lastSuccessMs;
    if (age >= _syncInterval.inMilliseconds) {
      await syncKind(kind);
    }
  }

  // Compatibility: sync all kinds.
  Future<void> syncNow({bool force = false}) async {
    await syncAll(force: force);
  }

  Future<void> syncAll({bool force = false}) async {
    final settings = Get.find<SettingsScreenController>();
    final server = settings.activeServer;
    if (server == null || server.type == ServerType.youtubeMusic) return;

    await Future.wait(
      LibraryKind.values.map((kind) => syncKind(kind, force: force)),
    );
    _updateAggregateStatus();
  }

  Future<void> syncKind(LibraryKind kind, {bool force = false}) async {
    if (_syncInProgressByKind[kind] == true) return;

    final settings = Get.find<SettingsScreenController>();
    final server = settings.activeServer;
    if (server == null || server.type == ServerType.youtubeMusic) return;

    final failures = _consecutiveFailuresByKind[kind] ?? 0;
    if (failures > 0) {
      final lastFailureMs = _lastFailureMsByKind[kind] ?? 0;
      final elapsed =
          DateTime.now().millisecondsSinceEpoch - lastFailureMs;
      if (elapsed < librarySyncFailureRetryDelay(failures).inMilliseconds) {
        return;
      }
    }

    _syncInProgressByKind[kind] = true;
    isSyncingByKind[kind] = true;
    _updateAggregateStatus();

    try {
      final metaBox = await _openMetaBox(server.id);
      final now = DateTime.now().millisecondsSinceEpoch;
      await metaBox.put(_metaKey(kind, 'lastAttemptMs'), now);

      if (!force) {
        final lastSuccessMs = metaBox.get(_metaKey(kind, 'lastSuccessMs'));
        if (lastSuccessMs is int &&
            now - lastSuccessMs < _syncInterval.inMilliseconds) {
          _syncInProgressByKind[kind] = false;
          isSyncingByKind[kind] = false;
          _updateAggregateStatus();
          return;
        }
      }

      final backend = Get.find<SettingsScreenController>().currentBackend;
      switch (kind) {
        case LibraryKind.songs:
          final songs = await backend.getLibrarySongs();
          await _replaceBoxValues(
            await _openCacheBox(librarySongsCacheBoxName(server.id)),
            songs,
          );
          break;
        case LibraryKind.playlists:
          final playlists = await backend.getLibraryPlaylists();
          await _replaceBoxValues(
            await _openCacheBox(libraryPlaylistsCacheBoxName(server.id)),
            playlists.map((e) => e.toJson()).toList(),
          );
          break;
        case LibraryKind.albums:
          final albums = await backend.getLibraryAlbums();
          await _replaceBoxValues(
            await _openCacheBox(libraryAlbumsCacheBoxName(server.id)),
            albums.map((e) => e.toJson()).toList(),
          );
          break;
        case LibraryKind.artists:
          final artists = await backend.getLibraryArtists();
          await _replaceBoxValues(
            await _openCacheBox(libraryArtistsCacheBoxName(server.id)),
            artists.map((e) => e.toJson()).toList(),
          );
          break;
      }

      final successTs = DateTime.now().millisecondsSinceEpoch;
      await metaBox.putAll({
        _metaKey(kind, 'lastSuccessMs'): successTs,
        _metaKey(kind, 'lastError'): '',
      });

      lastSuccessMsByKind[kind] = successTs;
      lastErrorByKind[kind] = '';
      _consecutiveFailuresByKind[kind] = 0;
      syncVersionByKind[kind] = (syncVersionByKind[kind] ?? 0) + 1;
      syncVersion.value++;
    } catch (e) {
      final metaBox = await _openMetaBox(server.id);
      await metaBox.put(_metaKey(kind, 'lastError'), e.toString());
      lastErrorByKind[kind] = e.toString();
      final streak = (_consecutiveFailuresByKind[kind] ?? 0) + 1;
      _consecutiveFailuresByKind[kind] = streak;
      _lastFailureMsByKind[kind] = DateTime.now().millisecondsSinceEpoch;
      if (streak == 1) {
        printERROR('Library ${kind.name} sync failed: $e');
      }
    } finally {
      _syncInProgressByKind[kind] = false;
      isSyncingByKind[kind] = false;
      _updateAggregateStatus();
    }
  }

  String _metaKey(LibraryKind kind, String suffix) => '${kind.name}_$suffix';

  void _updateAggregateStatus() {
    bool anySyncing = false;
    int? latestSuccess;
    String latestErr = '';
    for (final kind in LibraryKind.values) {
      if (isSyncingByKind[kind] == true) anySyncing = true;
      final ts = lastSuccessMsByKind[kind];
      if (ts != null && (latestSuccess == null || ts > latestSuccess)) {
        latestSuccess = ts;
      }
      final err = lastErrorByKind[kind] ?? '';
      if (err.isNotEmpty) latestErr = err;
    }
    isSyncing.value = anySyncing;
    lastSyncTimeMs.value = latestSuccess;
    lastError.value = latestErr;
  }

  Future<List<MediaItem>> getCachedSongs(int serverId) async {
    final box = await _openCacheBox(librarySongsCacheBoxName(serverId));
    final songs = <MediaItem>[];
    var skippedCount = 0;
    for (final item in box.values) {
      if (item is! Map) {
        skippedCount++;
        continue;
      }
      final song = MediaItemBuilder.fromJson(Map<dynamic, dynamic>.from(item));
      if (song.id.isEmpty && song.title.isEmpty) {
        skippedCount++;
        continue;
      }
      songs.add(song);
    }
    if (skippedCount > 0) {
      printWarning(
        "Skipped $skippedCount invalid cached song rows for server $serverId",
      );
    }
    return songs;
  }

  Future<List<Album>> getCachedAlbums(int serverId) async {
    final box = await _openCacheBox(libraryAlbumsCacheBoxName(serverId));
    return box.values
        .map<Album?>((item) => Album.fromJson(item))
        .whereType<Album>()
        .toList();
  }

  Future<List<Artist>> getCachedArtists(int serverId) async {
    final box = await _openCacheBox(libraryArtistsCacheBoxName(serverId));
    return box.values
        .map<Artist?>((item) => Artist.fromJson(item))
        .whereType<Artist>()
        .toList();
  }

  Future<void> cachePlaylistSongs(
    int serverId,
    String playlistId,
    List<MediaItem> songs,
  ) async {
    final box = await _openCacheBox(
      serverPlaylistSongsCacheBoxName(serverId, playlistId),
    );
    await _replaceBoxValues(
      box,
      songs.map(MediaItemBuilder.toJson).toList(),
    );
  }

  Future<List<MediaItem>?> getCachedPlaylistSongs(
    int serverId,
    String playlistId,
  ) async {
    final boxName = serverPlaylistSongsCacheBoxName(serverId, playlistId);
    if (!await Hive.boxExists(boxName)) return null;
    final box = await _openCacheBox(boxName);
    final songs = <MediaItem>[];
    for (final item in box.values) {
      if (item is! Map) continue;
      final song = MediaItemBuilder.fromJson(Map<dynamic, dynamic>.from(item));
      if (song.id.isNotEmpty || song.title.isNotEmpty) {
        songs.add(song);
      }
    }
    return songs;
  }

  Future<List<Playlist>> getCachedPlaylists(int serverId) async {
    final box = await _openCacheBox(libraryPlaylistsCacheBoxName(serverId));
    return box.values
        .map<Playlist?>((item) => Playlist.fromJson(item))
        .whereType<Playlist>()
        .toList();
  }

  Future<void> _loadCurrentServerSyncMeta() async {
    _consecutiveFailuresByKind.clear();
    _lastFailureMsByKind.clear();
    final settings = Get.find<SettingsScreenController>();
    final server = settings.activeServer;
    if (server == null || server.type == ServerType.youtubeMusic) {
      for (final kind in LibraryKind.values) {
        lastSuccessMsByKind[kind] = null;
        lastErrorByKind[kind] = '';
      }
      _updateAggregateStatus();
      return;
    }

    final box = await _openMetaBox(server.id);
    for (final kind in LibraryKind.values) {
      final ts = box.get(_metaKey(kind, 'lastSuccessMs'));
      final err = box.get(_metaKey(kind, 'lastError'));
      lastSuccessMsByKind[kind] = ts is int ? ts : null;
      lastErrorByKind[kind] = err is String ? err : '';
    }
    _updateAggregateStatus();
  }

  void _startPeriodicSync() {
    _timer?.cancel();
    _timer = Timer.periodic(_syncInterval, (_) {
      maybeSyncAllIfStale();
    });
  }

  Future<Box> _openCacheBox(String name) async {
    return Hive.isBoxOpen(name) ? Hive.box(name) : await Hive.openBox(name);
  }

  Future<Box> _openMetaBox(int serverId) async {
    final name = librarySyncMetaBoxName(serverId);
    return Hive.isBoxOpen(name) ? Hive.box(name) : await Hive.openBox(name);
  }

  Future<void> _replaceBoxValues(Box box, List<dynamic> values) async {
    await box.clear();
    if (values.isEmpty) return;
    final payload = <int, dynamic>{};
    for (var i = 0; i < values.length; i++) {
      payload[i] = values[i];
    }
    await box.putAll(payload);
  }
}
