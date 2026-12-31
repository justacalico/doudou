import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';

import 'models.dart';

class DoudouApiException implements Exception {
  DoudouApiException({
    required this.message,
    this.code = 'request_failed',
    this.statusCode,
    this.details,
  });

  final String message;
  final String code;
  final int? statusCode;
  final dynamic details;

  @override
  String toString() => message;
}

class DoudouApiClient {
  DoudouApiClient({
    required String baseUrl,
    Dio? dio,
    this.token,
  })  : baseUrl = normalizeBaseUrl(baseUrl),
        dio = dio ??
            Dio(BaseOptions(connectTimeout: const Duration(seconds: 10)));

  String baseUrl;
  final Dio dio;
  String? token;

  static String normalizeBaseUrl(String value) {
    var url = value.trim();
    if (url.isEmpty) return '';
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      url = 'http://$url';
    }
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    return url;
  }

  Options get _options => Options(headers: {
        if (token != null && token!.isNotEmpty)
          'Authorization': 'Bearer $token',
      });

  Uri _uri(String path, [Map<String, dynamic>? query]) =>
      _uriWithBase(baseUrl, path, query);

  Uri _uriWithBase(String base, String path, [Map<String, dynamic>? query]) {
    final parameters = <String, String>{};
    query?.forEach((key, value) {
      if (value != null) parameters[key] = value.toString();
    });
    return Uri.parse('$base$path').replace(
      queryParameters: parameters.isEmpty ? null : parameters,
    );
  }

  Future<Response<T>> _request<T>(
    String method,
    String path, {
    Map<String, dynamic>? query,
    dynamic data,
    String? contentType,
  }) async {
    try {
      return await dio.request<T>(
        _uri(path, query).toString(),
        data: data,
        options: _options.copyWith(method: method, contentType: contentType),
      );
    } on DioException catch (e) {
      final fallback = _plainHttpFallbackBase(e);
      if (fallback == null) throw _apiException(e);
      try {
        final response = await dio.request<T>(
          _uriWithBase(fallback, path, query).toString(),
          data: data,
          options: _options.copyWith(method: method, contentType: contentType),
        );
        baseUrl = fallback;
        return response;
      } on DioException catch (retryError) {
        final retryData = retryError.response?.data;
        if (retryData is Map && retryData['error'] is Map) {
          baseUrl = fallback;
        }
        throw _apiException(retryError);
      }
    }
  }

  String? _plainHttpFallbackBase(DioException error) {
    if (!baseUrl.startsWith('https://')) return null;
    if (error.error is! HandshakeException) return null;
    return 'http://${baseUrl.substring(8)}';
  }

  DoudouApiException _apiException(DioException error) {
    final data = error.response?.data;
    if (data is Map && data['error'] is Map) {
      final body = Map<String, dynamic>.from(data['error'] as Map);
      return DoudouApiException(
        message: body['message']?.toString() ??
            error.message ??
            'Server request failed',
        code: body['code']?.toString() ?? 'request_failed',
        statusCode: error.response?.statusCode,
        details: body['details'],
      );
    }
    final cause = error.error?.toString();
    return DoudouApiException(
      message: error.message ??
          (cause != null && cause.isNotEmpty
              ? 'Server request failed: $cause'
              : 'Server request failed'),
      statusCode: error.response?.statusCode,
    );
  }

  Map<String, dynamic> _object(Response<dynamic> response) {
    final data = response.data;
    if (data is Map) return data.cast<String, dynamic>();
    throw DoudouApiException(message: 'Server returned an invalid response');
  }

  List<Map<String, dynamic>> _list(Response<dynamic> response) {
    final data = response.data;
    if (data is List) {
      return data
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList();
    }
    throw DoudouApiException(message: 'Server returned an invalid response');
  }

  Future<ServerMeta> meta() async =>
      ServerMeta.fromJson(_object(await _request('GET', '/api/v1/meta')));

  Future<bool> setupRequired() async {
    final data = _object(await _request('GET', '/api/v1/setup/status'));
    return data['required'] == true;
  }

  Future<LoginResult> setup({
    required String username,
    required String password,
  }) async {
    final data = _object(await _request('POST', '/api/v1/setup', data: {
      'username': username,
      'password': password,
    }));
    final result = LoginResult.fromJson(data);
    token = result.token;
    return result;
  }

  Future<LoginResult> login({
    required String username,
    required String password,
    String? deviceName,
  }) async {
    final data = _object(await _request('POST', '/api/v1/auth/login', data: {
      'username': username,
      'password': password,
      'device_name': deviceName,
    }));
    final result = LoginResult.fromJson(data);
    token = result.token;
    return result;
  }

  Future<List<ApiSession>> sessions() async =>
      _list(await _request('GET', '/api/v1/auth/sessions'))
          .map(ApiSession.fromJson)
          .toList();

  Future<void> revokeSession(String id) async {
    await _request('DELETE', '/api/v1/auth/sessions/$id');
  }

  Future<ApiDownloadSummary> downloadSummary({String? deviceId}) async =>
      ApiDownloadSummary.fromJson(
        _object(await _request('GET', '/api/v1/downloads/summary', query: {
          'device_id': deviceId,
        })),
      );

  Future<String> createUpstreamPlaylist(
    String backendId,
    String name, {
    List<String> songIds = const [],
  }) async {
    final data = _object(await _request(
      'POST',
      '/api/v1/backends/$backendId/playlists',
      data: {'name': name, 'song_ids': songIds},
    ));
    return data['id'] as String;
  }

  Future<void> addUpstreamPlaylistItems(
    String backendId,
    String playlistId,
    List<String> songIds,
  ) async {
    await _request(
      'POST',
      '/api/v1/backends/$backendId/playlists/$playlistId/items',
      data: {'song_ids': songIds},
    );
  }

  Future<void> removeUpstreamPlaylistItems(
    String backendId,
    String playlistId,
    List<String> songIds,
  ) async {
    await _request(
      'DELETE',
      '/api/v1/backends/$backendId/playlists/$playlistId/items',
      data: {'song_ids': songIds},
    );
  }

  Future<void> runServerUpdate() async {
    await _request('POST', '/api/v1/admin/update');
  }

  Future<void> runServerRollback() async {
    await _request('POST', '/api/v1/admin/rollback');
  }

  Future<void> restartServer() async {
    await _request('POST', '/api/v1/admin/restart');
  }

  Stream<DoudouServerEvent> events({int since = 0}) async* {
    final response = await dio.request<ResponseBody>(
      _uri('/api/v1/events', {'since': since}).toString(),
      options: _options.copyWith(
        method: 'GET',
        responseType: ResponseType.stream,
        headers: {
          ...?_options.headers,
          'Accept': 'text/event-stream',
        },
      ),
    );
    final body = response.data;
    if (body == null) {
      throw DoudouApiException(message: 'Server returned no event stream');
    }
    var buffer = '';
    await for (final chunk in body.stream) {
      buffer += utf8.decode(chunk, allowMalformed: true);
      var end = buffer.indexOf('\n\n');
      while (end >= 0) {
        final block = buffer.substring(0, end);
        buffer = buffer.substring(end + 2);
        final event = parseDoudouSseEvent(block);
        if (event != null) yield event;
        end = buffer.indexOf('\n\n');
      }
    }
  }

  Future<void> logout() async {
    await _request('POST', '/api/v1/auth/logout');
    token = null;
  }

  Future<ApiUser> me() async =>
      ApiUser.fromJson(_object(await _request('GET', '/api/v1/auth/me')));

  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    await _request('PUT', '/api/v1/auth/password', data: {
      'current_password': currentPassword,
      'new_password': newPassword,
    });
  }

  Future<List<ApiBackend>> backends() async {
    final response = await _request('GET', '/api/v1/backends');
    if (response.data == null) return [];
    return _list(response).map(ApiBackend.fromJson).toList();
  }

  Future<List<ApiUser>> users() async =>
      _list(await _request('GET', '/api/v1/admin/users'))
          .map(ApiUser.fromJson)
          .toList();

  Future<ApiUser> createUser({
    required String username,
    required String password,
    required String role,
  }) async =>
      ApiUser.fromJson(
          _object(await _request('POST', '/api/v1/admin/users', data: {
        'username': username,
        'password': password,
        'role': role,
      })));

  Future<ApiUser> updateUser(
    String id, {
    String? password,
    String? role,
    bool? disabled,
  }) async =>
      ApiUser.fromJson(
          _object(await _request('PUT', '/api/v1/admin/users/$id', data: {
        'password': password,
        'role': role,
        'disabled': disabled,
      })));

  Future<void> deleteUser(String id) async {
    await _request('DELETE', '/api/v1/admin/users/$id');
  }

  static const _hmbChunkSize = 8 * 1024 * 1024;

  Future<ApiImportReport> importHmb(List<int> bytes, {String? userId}) async {
    if (bytes.length <= _hmbChunkSize) {
      return ApiImportReport.fromJson(_object(await _request(
        'POST',
        '/api/v1/admin/import/hmb',
        query: {'user_id': userId},
        data: Stream<List<int>>.value(bytes),
        contentType: "application/octet-stream",
      )));
    }
    final uploadId = _randomUploadId();
    try {
      for (var offset = 0; offset < bytes.length; offset += _hmbChunkSize) {
        final end = min(offset + _hmbChunkSize, bytes.length);
        await _request(
          'POST',
          '/api/v1/admin/import/hmb/uploads/$uploadId/chunks',
          query: {'offset': offset},
          data: Stream<List<int>>.value(bytes.sublist(offset, end)),
          contentType: "application/octet-stream",
        );
      }
      return ApiImportReport.fromJson(_object(await _request(
        'POST',
        '/api/v1/admin/import/hmb/uploads/$uploadId/finish',
        query: {'user_id': userId},
      )));
    } catch (_) {
      try {
        await _request('DELETE', '/api/v1/admin/import/hmb/uploads/$uploadId');
      } catch (_) {}
      rethrow;
    }
  }

  static String _randomUploadId() {
    final random = Random.secure();
    final values = List<int>.generate(16, (_) => random.nextInt(256));
    return values.map((value) => value.toRadixString(16).padLeft(2, '0')).join();
  }

  Future<Map<String, ApiPage<ApiMediaItem>>> search(
    String query, {
    String? backendId,
    String? cursor,
    int? limit,
  }) async {
    final data =
        _object(await _request('GET', '/api/v1/catalog/search', query: {
      'q': query,
      'backend_id': backendId,
      'cursor': cursor,
      'limit': limit,
    }));
    return {
      for (final kind in ['songs', 'albums', 'artists'])
        kind: ApiPage.fromJson(
          Map<String, dynamic>.from(data[kind] as Map? ?? const {'items': []}),
          ApiMediaItem.fromJson,
        ),
    };
  }

  Future<ApiPage<ApiMediaItem>> library(
    String kind, {
    String? backendId,
    String? cursor,
    int? limit,
  }) async =>
      ApiPage.fromJson(
        _object(await _request('GET', '/api/v1/catalog/$kind', query: {
          'backend_id': backendId,
          'cursor': cursor,
          'limit': limit,
        })),
        ApiMediaItem.fromJson,
      );

  Future<List<ApiMediaItem>> albumTracks(
    String backendItemId, {
    String? backendId,
  }) async =>
      _list(await _request('GET',
              '/api/v1/catalog/albums/${Uri.encodeComponent(backendItemId)}/tracks',
              query: {
            'backend_id': backendId,
          }))
          .map(ApiMediaItem.fromJson)
          .toList();

  Future<ApiPage<ApiMediaItem>> favorites({String? cursor, int? limit}) async =>
      ApiPage.fromJson(
        _object(await _request('GET', '/api/v1/favorites', query: {
          'cursor': cursor,
          'limit': limit,
        })),
        ApiMediaItem.fromJson,
      );

  Future<ApiMediaItem> addFavorite(ApiMediaItem media) async =>
      ApiMediaItem.fromJson(
        _object(await _request('PUT', '/api/v1/favorites',
            data: {'media': media.toInputJson()})),
      );

  Future<void> removeFavorite(String mediaId) async {
    await _request('DELETE', '/api/v1/favorites/$mediaId');
  }

  Future<List<ApiPlaylist>> playlists() async =>
      _list(await _request('GET', '/api/v1/playlists'))
          .map(ApiPlaylist.fromJson)
          .toList();

  Future<ApiPlaylist> createPlaylist(String title,
          {String? description}) async =>
      ApiPlaylist.fromJson(
          _object(await _request('POST', '/api/v1/playlists', data: {
        'title': title,
        'description': description,
      })));

  Future<ApiPlaylist> updatePlaylist(String id, String title,
          {String? description}) async =>
      ApiPlaylist.fromJson(
          _object(await _request('PUT', '/api/v1/playlists/$id', data: {
        'title': title,
        'description': description,
      })));

  Future<void> deletePlaylist(String id) async {
    await _request('DELETE', '/api/v1/playlists/$id');
  }

  Future<ApiPage<ApiMediaItem>> playlistItems(
    String playlistId, {
    String? cursor,
    int? limit,
  }) async =>
      ApiPage.fromJson(
        _object(await _request('GET', '/api/v1/playlists/$playlistId/items',
            query: {
              'cursor': cursor,
              'limit': limit,
            })),
        ApiMediaItem.fromJson,
      );

  Future<ApiMediaItem> addPlaylistItem(
          String playlistId, ApiMediaItem media) async =>
      ApiMediaItem.fromJson(_object(
          await _request('POST', '/api/v1/playlists/$playlistId/items', data: {
        'media': media.toInputJson(),
      })));

  Future<void> removePlaylistItem(String playlistId, String mediaId) async {
    await _request('DELETE', '/api/v1/playlists/$playlistId/items/$mediaId');
  }

  Future<ApiPage<ApiHistoryEntry>> history(
          {String? cursor, int? limit}) async =>
      ApiPage.fromJson(
        _object(await _request('GET', '/api/v1/playback/history', query: {
          'cursor': cursor,
          'limit': limit,
        })),
        ApiHistoryEntry.fromJson,
      );

  Future<ApiPage<ApiProgressEntry>> progress(
          {String? cursor, int? limit}) async =>
      ApiPage.fromJson(
        _object(await _request('GET', '/api/v1/playback/progress', query: {
          'cursor': cursor,
          'limit': limit,
        })),
        ApiProgressEntry.fromJson,
      );

  Future<List<ApiDownloadRecord>> downloads({String? deviceId}) async =>
      _list(await _request('GET', '/api/v1/downloads', query: {
        'device_id': deviceId,
      }))
          .map(ApiDownloadRecord.fromJson)
          .toList();

  Future<void> putProgress({
    required ApiMediaItem media,
    required int positionMs,
    int? durationMs,
    String? deviceId,
  }) async {
    await _request('PUT', '/api/v1/playback/progress', data: {
      'media': media.toInputJson(),
      'position_ms': positionMs,
      'duration_ms': durationMs,
      'device_id': deviceId,
    });
  }

  Future<void> addHistory({
    required ApiMediaItem media,
    int? positionMs,
    String? deviceId,
  }) async {
    await _request('POST', '/api/v1/playback/history', data: {
      'media': media.toInputJson(),
      'position_ms': positionMs,
      'device_id': deviceId,
    });
  }

  Future<void> putQueue({
    required String deviceId,
    required List<ApiMediaItem> media,
    required int currentIndex,
    required int positionMs,
  }) async {
    await _request('PUT', '/api/v1/playback/queue/$deviceId', data: {
      'device_id': deviceId,
      'media': media.map((e) => e.toInputJson()).toList(),
      'current_index': currentIndex,
      'position_ms': positionMs,
    });
  }

  Future<void> putDownload({
    required String deviceId,
    required ApiMediaItem media,
    required String state,
    int? fileSize,
  }) async {
    await _request('PUT', '/api/v1/downloads', data: {
      'device_id': deviceId,
      'media': media.toInputJson(),
      'state': state,
      'file_size': fileSize,
    });
  }

  Future<ApiQueueState> queue(String deviceId) async => ApiQueueState.fromJson(
        _object(await _request('GET', '/api/v1/playback/queue/$deviceId')),
      );

  String absoluteUrl(String pathOrUrl) {
    if (pathOrUrl.startsWith('http://') || pathOrUrl.startsWith('https://')) {
      return pathOrUrl;
    }
    return '$baseUrl$pathOrUrl';
  }
}
