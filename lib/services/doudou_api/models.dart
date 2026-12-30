class ApiMediaItem {
  ApiMediaItem({
    required this.id,
    required this.backendId,
    required this.backendItemId,
    required this.kind,
    required this.title,
    required this.artists,
    this.album,
    this.albumId,
    this.durationSeconds,
    this.artworkUrl,
    required this.streamUrl,
    this.metadata = const {},
  });

  final String id;
  final String backendId;
  final String backendItemId;
  final String kind;
  final String title;
  final List<String> artists;
  final String? album;
  final String? albumId;
  final int? durationSeconds;
  final String? artworkUrl;
  final String streamUrl;
  final Map<String, dynamic> metadata;

  factory ApiMediaItem.fromJson(Map<String, dynamic> json) => ApiMediaItem(
        id: json['id'] as String,
        backendId: json['backend_id'] as String,
        backendItemId: json['backend_item_id'] as String,
        kind: json['kind'] as String? ?? 'song',
        title: json['title'] as String? ?? 'Unknown',
        artists: (json['artists'] as List? ?? const [])
            .map((e) => e.toString())
            .toList(),
        album: json['album'] as String?,
        albumId: json['album_id'] as String?,
        durationSeconds: (json['duration_seconds'] as num?)?.toInt(),
        artworkUrl: json['artwork_url'] as String?,
        streamUrl: json['stream_url'] as String? ?? '',
        metadata:
            Map<String, dynamic>.from(json['metadata'] as Map? ?? const {}),
      );

  Map<String, dynamic> toInputJson() => {
        'backend_id': backendId,
        'backend_item_id': backendItemId,
        'kind': kind,
        'title': title,
        'artists': artists,
        'album': album,
        'album_id': albumId,
        'duration_seconds': durationSeconds,
        'artwork_url': artworkUrl,
        'metadata': metadata,
      };
}

class ApiPage<T> {
  ApiPage({required this.items, this.nextCursor});

  final List<T> items;
  final String? nextCursor;

  factory ApiPage.fromJson(
    Map<String, dynamic> json,
    T Function(Map<String, dynamic>) parse,
  ) =>
      ApiPage(
        items: (json['items'] as List? ?? const [])
            .whereType<Map>()
            .map((e) => parse(e.cast<String, dynamic>()))
            .toList(),
        nextCursor: json['next_cursor'] as String?,
      );
}

class ApiUser {
  ApiUser({
    required this.id,
    required this.username,
    required this.role,
    this.disabled = false,
  });

  final String id;
  final String username;
  final String role;
  final bool disabled;

  bool get isAdmin => role == 'admin';

  factory ApiUser.fromJson(Map<String, dynamic> json) => ApiUser(
        id: json['id'] as String,
        username: json['username'] as String,
        role: json['role'] as String? ?? 'user',
        disabled: json['disabled_at'] != null,
      );
}

class ApiBackend {
  ApiBackend({
    required this.id,
    required this.name,
    required this.kind,
    required this.baseUrl,
    this.username,
    required this.enabled,
    required this.capabilities,
  });

  final String id;
  final String name;
  final String kind;
  final String baseUrl;
  final String? username;
  final bool enabled;
  final List<String> capabilities;

  factory ApiBackend.fromJson(Map<String, dynamic> json) => ApiBackend(
        id: json['id'] as String,
        name: json['name'] as String? ?? 'Backend',
        kind: json['kind'] as String? ?? 'subsonic',
        baseUrl: json['base_url'] as String? ?? '',
        username: json['username'] as String?,
        enabled: json['enabled'] as bool? ?? true,
        capabilities: (json['capabilities'] as List? ?? const [])
            .map((e) => e.toString())
            .toList(),
      );
}

class ApiPlaylist {
  ApiPlaylist({
    required this.id,
    required this.ownerId,
    required this.title,
    this.description,
    required this.itemCount,
  });

  final String id;
  final String ownerId;
  final String title;
  final String? description;
  final int itemCount;

  factory ApiPlaylist.fromJson(Map<String, dynamic> json) => ApiPlaylist(
        id: json['id'] as String,
        ownerId: json['owner_id'] as String,
        title: json['title'] as String? ?? 'Playlist',
        description: json['description'] as String?,
        itemCount: (json['item_count'] as num?)?.toInt() ?? 0,
      );
}

class ApiHistoryEntry {
  ApiHistoryEntry({
    required this.id,
    required this.media,
    required this.playedAt,
    this.positionMs,
    this.deviceId,
  });

  final String id;
  final ApiMediaItem media;
  final DateTime playedAt;
  final int? positionMs;
  final String? deviceId;

  factory ApiHistoryEntry.fromJson(Map<String, dynamic> json) =>
      ApiHistoryEntry(
        id: json['id'] as String,
        media: ApiMediaItem.fromJson(
            Map<String, dynamic>.from(json['media'] as Map)),
        playedAt: DateTime.parse(json['played_at'] as String),
        positionMs: (json['position_ms'] as num?)?.toInt(),
        deviceId: json['device_id'] as String?,
      );
}

class ApiProgressEntry {
  ApiProgressEntry({
    required this.media,
    required this.positionMs,
    this.durationMs,
    this.deviceId,
    required this.updatedAt,
  });

  final ApiMediaItem media;
  final int positionMs;
  final int? durationMs;
  final String? deviceId;
  final DateTime updatedAt;

  factory ApiProgressEntry.fromJson(Map<String, dynamic> json) =>
      ApiProgressEntry(
        media: ApiMediaItem.fromJson(
            Map<String, dynamic>.from(json['media'] as Map)),
        positionMs: (json['position_ms'] as num?)?.toInt() ?? 0,
        durationMs: (json['duration_ms'] as num?)?.toInt(),
        deviceId: json['device_id'] as String?,
        updatedAt: DateTime.parse(json['updated_at'] as String),
      );
}

class ApiDownloadRecord {
  ApiDownloadRecord({
    required this.deviceId,
    required this.media,
    required this.state,
    this.fileSize,
    required this.updatedAt,
  });

  final String deviceId;
  final ApiMediaItem media;
  final String state;
  final int? fileSize;
  final DateTime updatedAt;

  factory ApiDownloadRecord.fromJson(Map<String, dynamic> json) =>
      ApiDownloadRecord(
        deviceId: json['device_id'] as String? ?? '',
        media: ApiMediaItem.fromJson(
            Map<String, dynamic>.from(json['media'] as Map)),
        state: json['state'] as String? ?? 'unknown',
        fileSize: (json['file_size'] as num?)?.toInt(),
        updatedAt: DateTime.parse(json['updated_at'] as String),
      );
}

class ApiQueueState {
  ApiQueueState({
    required this.deviceId,
    required this.media,
    required this.currentIndex,
    required this.positionMs,
  });

  final String deviceId;
  final List<ApiMediaItem> media;
  final int currentIndex;
  final int positionMs;

  factory ApiQueueState.fromJson(Map<String, dynamic> json) => ApiQueueState(
        deviceId: json['device_id'] as String? ?? '',
        media: (json['media'] as List? ?? const [])
            .whereType<Map>()
            .map((item) => ApiMediaItem.fromJson(item.cast<String, dynamic>()))
            .toList(),
        currentIndex: (json['current_index'] as num?)?.toInt() ?? 0,
        positionMs: (json['position_ms'] as num?)?.toInt() ?? 0,
      );
}

class ServerMeta {
  ServerMeta({
    required this.serverVersion,
    required this.apiVersion,
    required this.minimumClientVersion,
    required this.capabilities,
    required this.setupRequired,
    required this.securityWarnings,
    required this.updateCapable,
    this.latestVersion,
    required this.updateAvailable,
  });

  final String serverVersion;
  final String apiVersion;
  final String minimumClientVersion;
  final List<String> capabilities;
  final bool setupRequired;
  final List<String> securityWarnings;
  final bool updateCapable;
  final String? latestVersion;
  final bool updateAvailable;

  factory ServerMeta.fromJson(Map<String, dynamic> json) {
    final update = json['update'] as Map? ?? const {};
    return ServerMeta(
      serverVersion: json['server_version'] as String? ?? '',
      apiVersion: json['api_version'] as String? ?? '',
      minimumClientVersion: json['minimum_client_version'] as String? ?? '',
      capabilities: (json['capabilities'] as List? ?? const [])
          .map((e) => e.toString())
          .toList(),
      setupRequired: json['setup_required'] as bool? ?? false,
      securityWarnings: (json['security_warnings'] as List? ?? const [])
          .map((e) => e.toString())
          .toList(),
      updateCapable: update['capable'] as bool? ?? false,
      latestVersion: update['latest_version'] as String?,
      updateAvailable: update['update_available'] as bool? ?? false,
    );
  }
}

class LoginResult {
  LoginResult(
      {required this.token, required this.expiresAt, required this.user});

  final String token;
  final DateTime expiresAt;
  final ApiUser user;

  factory LoginResult.fromJson(Map<String, dynamic> json) => LoginResult(
        token: json['token'] as String,
        expiresAt: DateTime.parse(json['expires_at'] as String),
        user: ApiUser.fromJson(Map<String, dynamic>.from(json['user'] as Map)),
      );
}
