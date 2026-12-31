import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:get/get.dart';
import 'package:hive/hive.dart';

import '../../models/album.dart';
import '../../models/artist.dart';
import '../../models/playlist.dart';
import '../../models/server.dart';
import '../doudou_api/doudou_api_client.dart';
import '../doudou_api/models.dart';
import '../doudou_api/token_store.dart';
import '../doudou_auth_flow_service.dart';
import '../../ui/screens/Settings/settings_screen_controller.dart';
import 'backend_capabilities.dart';
import 'doudou_youtube_catalog.dart';
import 'youtube_music_backend.dart';
import 'music_backend.dart';

Future<LoginResult> doudouLoginOrSetup(
  DoudouApiClient client, {
  required String username,
  required String password,
}) async {
  try {
    return await client.login(
      username: username,
      password: password,
      deviceName: 'Doudou client',
    );
  } on DoudouApiException catch (e) {
    if (e.statusCode != 401 || !await client.setupRequired()) rethrow;
    return client.setup(username: username, password: password);
  }
}

Future<String> verifyDoudouServerCredentials({
  required String baseUrl,
  required String username,
  required String password,
  DoudouApiClient? client,
}) async {
  final effectiveClient = client ?? DoudouApiClient(baseUrl: baseUrl);
  await doudouLoginOrSetup(
    effectiveClient,
    username: username,
    password: password,
  );
  return effectiveClient.baseUrl;
}

class DoudouServerBackend extends MusicBackend {
  DoudouServerBackend(
    this.server, {
    DoudouApiClient? client,
    DoudouTokenStore? tokenStore,
  })  : client = client ?? DoudouApiClient(baseUrl: server.serverUrl ?? ''),
        tokenStore = tokenStore ?? SecureDoudouTokenStore();

  final SettingsServer server;
  final DoudouApiClient client;
  final DoudouTokenStore tokenStore;
  final _mediaByBackendItemId = <String, ApiMediaItem>{};
  final _mediaByServerId = <String, ApiMediaItem>{};
  Future<void>? _sessionTail;
  YouTubeMusicBackend? _clientDirectYouTube;
  String? _clientDirectYouTubeBackendId;
  bool _checkedClientDirectYouTube = false;

  static final _uuidPattern = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  String get _sessionKey => '${client.baseUrl}:${server.username ?? ''}';

  @override
  Future<bool> ping() async {
    try {
      await client.meta();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _ensureSession() {
    final running = _sessionTail;
    if (running != null) return running;
    final task = _openSession().whenComplete(() {
      _sessionTail = null;
    });
    _sessionTail = task;
    return task;
  }

  Future<void> _openSession() async {
    if (client.token != null && client.token!.isNotEmpty) return;
    final stored = await tokenStore.read(_sessionKey);
    if (stored != null && stored.isNotEmpty) {
      client.token = stored;
      try {
        await client.me();
        return;
      } on DoudouApiException {
        client.token = null;
        await tokenStore.delete(_sessionKey);
      }
    }
    final username = server.username ?? '';
    final password = server.password ?? '';
    if (username.isEmpty || password.isEmpty) {
      throw DoudouApiException(
          message: 'Doudou server username and password are required');
    }
    LoginResult result = await doudouLoginOrSetup(
      client,
      username: username,
      password: password,
    );
    if (result.user.passwordChangeRequired) {
      if (!Get.isRegistered<DoudouAuthFlowService>()) {
        throw DoudouApiException(
          message: 'Password must be changed before using the server',
          code: 'password_change_required',
        );
      }
      final replacementPassword =
          await Get.find<DoudouAuthFlowService>().requirePasswordChange(
        DoudouPasswordChangeRequest(
          serverId: server.id,
          baseUrl: client.baseUrl,
          username: username,
          currentPassword: password,
          token: result.token,
        ),
      );
      result = await client.login(
        username: username,
        password: replacementPassword,
        deviceName: 'Doudou client',
      );
    }
    await tokenStore.write(_sessionKey, result.token);
    _persistCorrectedServerUrl();
  }

  void _persistCorrectedServerUrl() {
    final stored = server.serverUrl ?? '';
    if (stored.isEmpty ||
        client.baseUrl == DoudouApiClient.normalizeBaseUrl(stored)) {
      return;
    }
    if (!Get.isRegistered<SettingsScreenController>()) return;
    Get.find<SettingsScreenController>().updateServer(
      server.id,
      serverUrl: client.baseUrl,
    );
  }

  Future<T> _call<T>(Future<T> Function() action) async {
    await _ensureSession();
    try {
      return await action();
    } on DoudouApiException catch (e) {
      if (e.statusCode != 401) rethrow;
      client.token = null;
      await tokenStore.delete(_sessionKey);
      await _ensureSession();
      return action();
    }
  }

  void _remember(ApiMediaItem media) {
    _mediaByBackendItemId[media.backendItemId] = media;
    _mediaByServerId[media.id] = media;
  }

  void _rememberAll(Iterable<ApiMediaItem> items) {
    for (final item in items) {
      _remember(item);
    }
  }

  ApiMediaItem? _mediaFor(String id) =>
      _mediaByBackendItemId[id] ??
      _mediaByServerId[id] ??
      (_uuidPattern.hasMatch(id) ? _mediaByServerId[id] : null);

  String _absolute(String value) => client.absoluteUrl(value);

  Map<String, dynamic> _track(ApiMediaItem media) {
    _remember(media);
    final duration = media.durationSeconds;
    final streamUrl = media.streamUrl.isEmpty ? '' : _absolute(media.streamUrl);
    final artworkUrl = media.artworkUrl == null || media.artworkUrl!.isEmpty
        ? ''
        : _absolute(media.artworkUrl!);
    return {
      'videoId': media.backendItemId,
      'title': media.title,
      'thumbnails': [
        {'url': artworkUrl}
      ],
      'artists': media.artists.map((name) => {'name': name}).toList(),
      'album': media.album == null
          ? null
          : {'name': media.album, 'id': media.albumId},
      'duration': duration,
      'url': streamUrl,
      'length': duration == null ? null : '${duration ~/ 60}:${duration % 60}',
      'backendType': media.metadata['backendType']?.toString() ?? 'doudou',
      'serverId': server.id,
      'doudouMediaId': media.id,
      'doudouBackendId': media.backendId,
    };
  }

  String _namespacedId(ApiMediaItem media) =>
      '${media.backendId}:${media.backendItemId}';

  (String?, String) _splitNamespacedId(String id) {
    if (id.length > 37 && id[36] == ':') {
      return (id.substring(0, 36), id.substring(37));
    }
    return (null, id);
  }

  Album _album(ApiMediaItem media) {
    final artworkUrl = media.artworkUrl == null || media.artworkUrl!.isEmpty
        ? ''
        : _absolute(media.artworkUrl!);
    return Album(
      title: media.title,
      browseId: _namespacedId(media),
      artists: media.artists.map((name) => {'name': name}).toList(),
      thumbnailUrl: artworkUrl,
      description: 'Album',
    );
  }

  Artist _artist(ApiMediaItem media) {
    final artworkUrl = media.artworkUrl == null || media.artworkUrl!.isEmpty
        ? ''
        : _absolute(media.artworkUrl!);
    return Artist(
      name: media.title,
      browseId: _namespacedId(media),
      thumbnailUrl: artworkUrl,
    );
  }

  Playlist _playlist(ApiPlaylist playlist) => Playlist(
        title: playlist.title,
        playlistId: playlist.id,
        thumbnailUrl: Playlist.thumbPlaceholderUrl,
        description: playlist.description ?? 'Playlist',
        songCount: playlist.itemCount.toString(),
        isCloudPlaylist: true,
        isMutable: true,
      );

  ApiMediaItem? _mediaFromTrackExtras(Map<String, dynamic>? extras) {
    final serverId = extras?['doudouMediaId']?.toString();
    if (serverId != null && _mediaByServerId.containsKey(serverId)) {
      return _mediaByServerId[serverId];
    }
    final backendItemId = extras?['videoId']?.toString();
    if (backendItemId != null &&
        _mediaByBackendItemId.containsKey(backendItemId)) {
      return _mediaByBackendItemId[backendItemId];
    }
    final backendId = extras?['doudouBackendId']?.toString();
    if (backendItemId == null || backendId == null) {
      return null;
    }
    final artists = (extras?['artists'] as List? ?? const [])
        .whereType<Map>()
        .map((artist) => artist['name']?.toString() ?? '')
        .where((name) => name.isNotEmpty)
        .toList();
    final album = extras?['album'];
    final thumbnails = extras?['thumbnails'] as List? ?? const [];
    final artworkUrl = thumbnails.isNotEmpty && thumbnails.first is Map
        ? (thumbnails.first as Map)['url']?.toString()
        : null;
    final restored = ApiMediaItem(
      id: serverId ?? '',
      backendId: backendId,
      backendItemId: backendItemId,
      kind: 'song',
      title: extras?['title']?.toString() ?? 'Unknown',
      artists: artists,
      album: album is Map ? album['name']?.toString() : null,
      albumId: album is Map ? album['id']?.toString() : null,
      durationSeconds: (extras?['duration'] as num?)?.toInt(),
      artworkUrl: artworkUrl,
      streamUrl: extras?['url']?.toString() ?? '',
      metadata: {
        if (extras?['backendType'] != null)
          'backendType': extras!['backendType'],
      },
    );
    _remember(restored);
    return restored;
  }

  Future<String> _deviceId() async {
    final box = await Hive.openBox('AppPrefs');
    final existing = box.get('doudouDeviceId');
    if (existing is String && existing.isNotEmpty) return existing;
    final random = Random.secure();
    final bytes = List.generate(12, (_) => random.nextInt(256));
    final id = base64UrlEncode(bytes).replaceAll('=', '');
    await box.put('doudouDeviceId', id);
    return id;
  }

  Stream<DoudouServerEvent> events({int since = 0}) async* {
    await _ensureSession();
    yield* client.events(since: since);
  }

  Future<ApiUser> currentUser() => _call(client.me);

  Future<List<ApiSession>> sessions() => _call(client.sessions);

  Future<void> revokeSession(String id) =>
      _call(() => client.revokeSession(id));

  Future<List<ApiUser>> serverUsers() => _call(client.users);

  Future<ApiUser> createServerUser({
    required String username,
    required String password,
    required String role,
  }) =>
      _call(() => client.createUser(
          username: username, password: password, role: role));

  Future<ApiUser> updateServerUser(
    String id, {
    String? password,
    String? role,
    bool? disabled,
  }) =>
      _call(() => client.updateUser(id,
          password: password, role: role, disabled: disabled));

  Future<void> deleteServerUser(String id) =>
      _call(() => client.deleteUser(id));

  Future<ApiImportReport> importHmbBackup(List<int> bytes, {String? userId}) =>
      _call(() => client.importHmb(bytes, userId: userId));

  Future<void> runServerUpdate() => _call(client.runServerUpdate);

  Future<void> runServerRollback() => _call(client.runServerRollback);

  Future<List<ApiDownloadRecord>> downloadRecords({String? deviceId}) =>
      _call(() => client.downloads(deviceId: deviceId));

  Future<ApiDownloadSummary> downloadSummary({String? deviceId}) =>
      _call(() => client.downloadSummary(deviceId: deviceId));

  Future<String> currentDeviceId() => _deviceId();

  Future<ServerMeta> serverMeta() => client.meta();

  void _rememberYouTubeCatalog(dynamic response, String backendId) {
    annotateYouTubeCatalog(response, backendId);
    for (final song in youtubeCatalogSongMaps(response)) {
      final artists = (song['artists'] as List? ?? const [])
          .whereType<Map>()
          .map((artist) => artist['name']?.toString() ?? '')
          .where((name) => name.isNotEmpty)
          .toList();
      final album = song['album'];
      final thumbnails = song['thumbnails'] as List? ?? const [];
      final artworkUrl = thumbnails.isNotEmpty && thumbnails.first is Map
          ? (thumbnails.first as Map)['url']?.toString()
          : null;
      _remember(ApiMediaItem(
        id: '',
        backendId: backendId,
        backendItemId: song['videoId'].toString(),
        kind: 'song',
        title: song['title']?.toString() ?? 'Unknown',
        artists: artists,
        album: album is Map ? album['name']?.toString() : null,
        albumId: album is Map ? album['id']?.toString() : null,
        durationSeconds: (song['duration'] as num?)?.toInt(),
        artworkUrl: artworkUrl,
        streamUrl: '',
        metadata: const {'backendType': 'youtubeMusic'},
      ));
    }
  }

  Future<(YouTubeMusicBackend, String)?> _clientDirectYouTubeCatalog() async {
    if (_checkedClientDirectYouTube) {
      final backend = _clientDirectYouTube;
      final backendId = _clientDirectYouTubeBackendId;
      return backend == null || backendId == null ? null : (backend, backendId);
    }
    _checkedClientDirectYouTube = true;
    try {
      final backends = await _call(client.backends);
      for (final backend in backends) {
        if (backend.kind == 'youtube_music' &&
            backend.enabled &&
            backend.capabilities.contains('catalog.client_direct')) {
          _clientDirectYouTube = YouTubeMusicBackend();
          _clientDirectYouTubeBackendId = backend.id;
          return (_clientDirectYouTube!, backend.id);
        }
      }
    } catch (_) {}
    return null;
  }

  @override
  BackendCapabilities get capabilities =>
      !_checkedClientDirectYouTube || _clientDirectYouTube != null
          ? BackendCapabilities.youtubeMusic
          : BackendCapabilities.doudou;

  @override
  Future<List<Artist>> getLibraryArtists() async {
    final page = await _call(() => client.library('artists', limit: 200));
    _rememberAll(page.items);
    return page.items.map(_artist).toList();
  }

  @override
  Future<List<Album>> getLibraryAlbums() async {
    final page = await _call(() => client.library('albums', limit: 200));
    _rememberAll(page.items);
    return page.items.map(_album).toList();
  }

  @override
  Future<List<Map<String, dynamic>>> getLibrarySongs() async {
    final page = await _call(() => client.library('songs', limit: 200));
    return page.items.map(_track).toList();
  }

  @override
  Future<List<Map<String, dynamic>>> getFavoriteSongs() async {
    final page = await _call(() => client.favorites(limit: 200));
    return page.items.map(_track).toList();
  }

  @override
  Future<List<Map<String, dynamic>>> getHistorySongs() async {
    final page = await _call(() => client.history(limit: 50));
    final media = page.items.map((entry) => entry.media).toList();
    _rememberAll(media);
    return media.map(_track).toList();
  }

  @override
  Future<void> setSongFavorite(String songId, bool favorite) async {
    final media = _mediaFor(songId);
    if (media == null) return;
    if (favorite) {
      await _call(() => client.addFavorite(media));
    } else {
      await _call(() => client.removeFavorite(media.id));
    }
  }

  @override
  Future<dynamic> getHome({int limit = 4}) async {
    final direct = await _clientDirectYouTubeCatalog();
    if (direct != null) {
      final response = await direct.$1.getHome(limit: limit);
      _rememberYouTubeCatalog(response, direct.$2);
      return response;
    }
    return [];
  }

  @override
  Future<List<Map<String, dynamic>>> getCharts(String category,
      {String? countryCode}) async {
    final direct = await _clientDirectYouTubeCatalog();
    if (direct != null) {
      final response =
          await direct.$1.getCharts(category, countryCode: countryCode);
      _rememberYouTubeCatalog(response, direct.$2);
      return response;
    }
    return [];
  }

  @override
  Future<Map<String, dynamic>> search(
    String query, {
    String? filter,
    String? scope,
    int limit = 30,
    bool ignoreSpelling = false,
    dynamic filterParams,
  }) async {
    final direct = await _clientDirectYouTubeCatalog();
    if (direct != null) {
      final response = await direct.$1.search(query,
          filter: filter,
          scope: scope,
          limit: limit,
          ignoreSpelling: ignoreSpelling,
          filterParams: filterParams);
      _rememberYouTubeCatalog(response, direct.$2);
      return response;
    }
    final result = await _call(() => client.search(query, limit: limit));
    final songs = result['songs']!.items.map(_track).toList();
    final albums = result['albums']!.items.map((item) {
      _remember(item);
      return {
        'browseId': _namespacedId(item),
        'title': item.title,
        'thumbnails': [
          {'url': item.artworkUrl == null ? '' : _absolute(item.artworkUrl!)}
        ],
      };
    }).toList();
    final artists = result['artists']!.items.map((item) {
      _remember(item);
      return {
        'browseId': _namespacedId(item),
        'title': item.title,
        'thumbnails': [
          {'url': item.artworkUrl == null ? '' : _absolute(item.artworkUrl!)}
        ],
      };
    }).toList();
    return {'Songs': songs, 'Albums': albums, 'Artists': artists};
  }

  @override
  Future<Map<String, dynamic>> getPlaylistOrAlbumSongs({
    String? playlistId,
    String? albumId,
    int limit = 3000,
    bool related = false,
    int suggestionsLimit = 0,
  }) async {
    final requestedId =
        playlistId?.isNotEmpty == true ? playlistId! : albumId ?? '';
    if (requestedId.isNotEmpty && !looksLikeUuid(requestedId)) {
      final direct = await _clientDirectYouTubeCatalog();
      if (direct != null) {
        final response = await direct.$1.getPlaylistOrAlbumSongs(
            playlistId: playlistId,
            albumId: albumId,
            limit: limit,
            related: related,
            suggestionsLimit: suggestionsLimit);
        _rememberYouTubeCatalog(response, direct.$2);
        return response;
      }
    }
    if (playlistId != null && playlistId.isNotEmpty) {
      final page =
          await _call(() => client.playlistItems(playlistId, limit: limit));
      return {
        'tracks': page.items.map(_track).toList(),
        'playlistId': playlistId,
      };
    }
    if (albumId != null && albumId.isNotEmpty) {
      final (backendId, backendItemId) = _splitNamespacedId(albumId);
      final items = await _call(
          () => client.albumTracks(backendItemId, backendId: backendId));
      return {
        'tracks': items.map(_track).toList(),
        'playlistId': albumId,
      };
    }
    return {'tracks': <dynamic>[], 'playlistId': ''};
  }

  @override
  Future<dynamic> getContentRelatedToSong(String videoId, String hlCode) async {
    final direct = await _clientDirectYouTubeCatalog();
    if (direct == null) return [];
    final response = await direct.$1.getContentRelatedToSong(videoId, hlCode);
    _rememberYouTubeCatalog(response, direct.$2);
    return response;
  }

  @override
  Future<String?> getStreamUrl(String mediaItemId) async {
    await _ensureSession();
    final media = _mediaFor(mediaItemId);
    if (media != null) return _absolute(media.streamUrl);
    if (_uuidPattern.hasMatch(mediaItemId)) {
      return _absolute('/api/v1/media/$mediaItemId/stream');
    }
    return null;
  }

  bool _ownsUrl(String url) {
    final target = Uri.tryParse(url);
    final base = Uri.tryParse(client.baseUrl);
    if (target == null || base == null) return false;
    if (!target.hasAuthority ||
        target.scheme != base.scheme ||
        target.host != base.host) {
      return false;
    }
    int port(Uri uri) => uri.hasPort
        ? uri.port
        : uri.scheme == 'https'
            ? 443
            : 80;
    return port(target) == port(base);
  }

  @override
  Map<String, String> mediaRequestHeaders(String url) {
    if (!_ownsUrl(url)) return const {};
    final token = client.token;
    if (token == null || token.isEmpty) return const {};
    return {'Authorization': 'Bearer $token'};
  }

  @override
  Future<Map<String, String>> mediaRequestHeadersFor(String url) async {
    if (!_ownsUrl(url)) return const {};
    await _ensureSession();
    return mediaRequestHeaders(url);
  }

  @override
  Future<List<Playlist>> getLibraryPlaylists() async {
    final items = await _call(client.playlists);
    return items.map(_playlist).toList();
  }

  @override
  Future<Map<String, dynamic>> getSearchContinuation(
    Map<String, dynamic> additionalParamsNext, {
    int limit = 10,
  }) async =>
      {};

  @override
  Future<String?> createPlaylist(String name,
      {List<String> songIds = const []}) async {
    final playlist = await _call(() => client.createPlaylist(name));
    for (final songId in songIds) {
      final media = _mediaFor(songId);
      if (media != null) {
        await _call(() => client.addPlaylistItem(playlist.id, media));
      }
    }
    return playlist.id;
  }

  @override
  Future<bool> addToPlaylist(String playlistId, List<String> songIds) async {
    var added = false;
    for (final songId in songIds) {
      final media = _mediaFor(songId);
      if (media == null) continue;
      await _call(() => client.addPlaylistItem(playlistId, media));
      added = true;
    }
    return added;
  }

  @override
  Future<bool> removeFromPlaylist(
      String playlistId, List<String> songIds) async {
    var removed = false;
    for (final songId in songIds) {
      final media = _mediaFor(songId);
      if (media == null) continue;
      await _call(() => client.removePlaylistItem(playlistId, media.id));
      removed = true;
    }
    return removed;
  }

  @override
  Future<void> reportHistory(Map<String, dynamic> track,
      {int? positionMs}) async {
    final media = _mediaFromTrackExtras(track);
    if (media == null) return;
    final deviceId = await _deviceId();
    await _call(() => client.addHistory(
          media: media,
          positionMs: positionMs,
          deviceId: deviceId,
        ));
  }

  @override
  Future<void> reportProgress(
    Map<String, dynamic> track, {
    required int positionMs,
    int? durationMs,
  }) async {
    final media = _mediaFromTrackExtras(track);
    if (media == null) return;
    final deviceId = await _deviceId();
    await _call(() => client.putProgress(
          media: media,
          positionMs: positionMs,
          durationMs: durationMs,
          deviceId: deviceId,
        ));
  }

  @override
  Future<void> syncQueue(
    List<Map<String, dynamic>> tracks, {
    required int currentIndex,
    required int positionMs,
  }) async {
    final media =
        tracks.map(_mediaFromTrackExtras).whereType<ApiMediaItem>().toList();
    final deviceId = await _deviceId();
    await _call(() => client.putQueue(
          deviceId: deviceId,
          media: media,
          currentIndex: currentIndex,
          positionMs: positionMs,
        ));
  }

  @override
  Future<Map<String, dynamic>?> loadQueue() async {
    try {
      final deviceId = await _deviceId();
      final queue = await _call(() => client.queue(deviceId));
      return {
        'tracks': queue.media.map(_track).toList(),
        'currentIndex': queue.currentIndex,
        'positionMs': queue.positionMs,
      };
    } on DoudouApiException catch (e) {
      if (e.statusCode == 404) return null;
      rethrow;
    }
  }

  @override
  Future<void> reportDownload(
    Map<String, dynamic> track, {
    required String state,
    int? fileSize,
  }) async {
    final media = _mediaFromTrackExtras(track);
    if (media == null) return;
    final deviceId = await _deviceId();
    await _call(() => client.putDownload(
          deviceId: deviceId,
          media: media,
          state: state,
          fileSize: fileSize,
        ));
  }
}
