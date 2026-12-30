import 'dart:async';
import '/utils/app_l10n.dart';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:dio/dio.dart';
import 'package:phonic/phonic.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';

import '../ui/screens/Album/album_screen_controller.dart';
import '../ui/screens/Playlist/playlist_screen_controller.dart';
import '/services/stream_service.dart';
import '../ui/widgets/snackbar.dart';
import '/services/permission_service.dart';
import '../ui/screens/Settings/settings_screen_controller.dart';
import '/utils/helper.dart';
import '/models/media_item_builder.dart';
import '/models/server.dart';
import '../ui/screens/Library/library_controller.dart';
import '/services/backend/backend_factory.dart';
import '/services/backend/doudou_server_backend.dart';
import '/services/download_storage.dart';
import 'music_service.dart';
import '../utils/server_storage.dart';
//import '../models/thumbnail.dart' as th;

@visibleForTesting
bool backendUsesDirectStreamDownload(String? backendType) {
  return backendType == 'jellyfin' ||
      backendType == 'subsonic' ||
      backendType == 'plex' ||
      backendType == 'doudou';
}

class Downloader extends GetxService {
  final _dio = Dio();
  MediaItem? currentSong;
  RxMap<String, List<MediaItem>> playlistQueue =
      <String, List<MediaItem>>{}.obs;
  final currentPlaylistId = "".obs;
  final songDownloadingProgress = 0.obs;
  final playlistDownloadingProgress = 0.obs;
  final isJobRunning = false.obs;

  RxList<MediaItem> songQueue = <MediaItem>[].obs;

  Future<bool> checkPermissionNDir() async {
    final settingsScreenController = Get.find<SettingsScreenController>();

    if (!settingsScreenController.isCurrentPathsupportDownDir &&
        !await PermissionService.getExtStoragePermission()) {
      return false;
    }

    String dirPath =
        Get.find<SettingsScreenController>().downloadLocationPath.string;
    // Fallback to app dir on Android 11+ if user somehow still has an external path
    if (PermissionService.isScopedStorage &&
        dirPath.contains('/storage/emulated/')) {
      dirPath = settingsScreenController.supportDirPath;
    }
    final directory = Directory(dirPath);
    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
    return true;
  }

  Future<void> downloadPlaylist(
      String playlistId, List<MediaItem> songList) async {
    if (!(await checkPermissionNDir())) return;

    // for toggle between downloading request & cancelling
    if (playlistQueue.containsKey(playlistId)) {
      songQueue.removeWhere((element) => songList.contains(element));
      playlistQueue.remove(playlistId);
      return;
    }

    playlistQueue[playlistId] = songList;
    songQueue.addAll(songList);

    if (isJobRunning.isFalse) {
      await triggerDownloadingJob();
    }
  }

  Future<void> download(MediaItem? song, {List<MediaItem>? songList}) async {
    if (!(await checkPermissionNDir())) return;
    if (songList != null) {
      songQueue.addAll(songList);
    } else {
      songQueue.add(song!);
    }
    if (isJobRunning.isFalse) {
      await triggerDownloadingJob();
    }
  }

  Future<void> triggerDownloadingJob() async {
    isJobRunning.value = true;
    // Loop instead of recursing: a queue that keeps growing used to build an
    // unbounded chain of unawaited calls.
    while (playlistQueue.isNotEmpty || songQueue.isNotEmpty) {
      //check if playlist download in queue => download playlistsongs else download from general songs queue
      if (playlistQueue.isNotEmpty) {
        for (String playlistId in playlistQueue.keys.toList()) {
          //checked in case download cancel request
          if (playlistQueue.containsKey(playlistId)) {
            currentPlaylistId.value = playlistId;
            final failures = await downloadSongList(
                (playlistQueue[playlistId]!).toList(),
                isPlaylist: true);
            // Only mark the playlist downloaded when every song made it;
            // marking partial downloads as complete hid silent gaps.
            if (failures == 0 &&
                Get.isRegistered<PlaylistScreenController>(
                    tag: Key(playlistId).hashCode.toString()) &&
                playlistQueue.containsKey(playlistId)) {
              Get.find<PlaylistScreenController>(
                      tag: Key(playlistId).hashCode.toString())
                  .isDownloaded
                  .value = true;
            }
            // in case of album
            else if (failures == 0 &&
                Get.isRegistered<AlbumScreenController>(
                    tag: Key(playlistId).hashCode.toString()) &&
                playlistQueue.containsKey(playlistId)) {
              Get.find<AlbumScreenController>(
                      tag: Key(playlistId).hashCode.toString())
                  .isDownloaded
                  .value = true;
            }
            playlistQueue.remove(playlistId);
          }
          currentPlaylistId.value = "";
          playlistDownloadingProgress.value = 0;
        }
      } else {
        await downloadSongList(songQueue.toList());
      }
    }
    isJobRunning.value = false;
    currentSong = null;
  }

  /// Lets tests substitute the actual file write so queue behaviour can be
  /// verified without touching the network or disk.
  @visibleForTesting
  Future<bool> Function(MediaItem song)? debugWriteFileStream;

  /// Downloads each song in [jobSongList]; returns how many songs failed so
  /// callers can tell a clean playlist download from a partial one.
  Future<int> downloadSongList(List<MediaItem> jobSongList,
      {bool isPlaylist = false}) async {
    var failures = 0;
    for (MediaItem song in jobSongList) {
      // intrrupt downloading task in case of playlist download cancel request
      if (isPlaylist && !playlistQueue.containsKey(currentPlaylistId.value)) {
        currentPlaylistId.value = "";
        playlistDownloadingProgress.value = 0;
        return failures;
      }

      if (!Hive.box(songDownloadsBoxName(currentServerId()))
          .containsKey(song.id)) {
        currentSong = song;
        songDownloadingProgress.value = 0;
        final write = debugWriteFileStream ?? writeFileStream;
        if (!await write(song)) failures++;
      }
      songQueue.remove(song);
      //for playlist downloading counter update
      if (isPlaylist) {
        playlistDownloadingProgress.value = jobSongList.indexOf(song) + 1;
      }
    }
    return failures;
  }

  Future<bool> writeFileStream(MediaItem song) async {
    final settingsScreenController = Get.find<SettingsScreenController>();
    final downloadingFormat = settingsScreenController.downloadingFormat.string;
    final backendType = song.extras?['backendType']?.toString();
    final isNonYouTube = backendUsesDirectStreamDownload(backendType);
    Audio? requiredAudioStream;
    if (!isNonYouTube) {
      final playerResponse = await StreamProvider.fetch(song.id);
      if (!playerResponse.playable) {
        _showDownloadSnack(playerResponse.errorKind == StreamErrorKind.network
            ? l10nFromPrefs().networkError
            : playerResponse.statusMSG);
        printINFO("Requested song is not downloadable. You may try again");
        return false;
      }

      requiredAudioStream = downloadingFormat == "opus"
          ? playerResponse.highestBitrateOpusAudio
          : playerResponse.highestBitrateMp4aAudio;
      requiredAudioStream ??= playerResponse.highestQualityAudio;
    } else {
      String? streamUrl = song.extras?['url']?.toString();
      if (streamUrl == null || streamUrl.isEmpty) {
        final rawServerId = song.extras?['serverId'];
        int? serverId;
        if (rawServerId is int) {
          serverId = rawServerId;
        } else if (rawServerId is String) {
          serverId = int.tryParse(rawServerId);
        }
        final servers = settingsScreenController.servers;
        if (serverId != null) {
          for (final server in servers) {
            if (server.id == serverId) {
              streamUrl = await createBackend(server).getStreamUrl(song.id);
              break;
            }
          }
        }
        streamUrl ??=
            await settingsScreenController.currentBackend.getStreamUrl(song.id);
      }

      if (streamUrl == null || streamUrl.isEmpty) {
        _showDownloadSnack(l10nFromPrefs().downloadError2);
        printINFO("No backend stream URL available for download");
        return false;
      }
      final ext = _suggestedExtensionForBackend(backendType, streamUrl);
      final codec = (ext == 'opus' || ext == 'ogg' || ext == 'webm')
          ? Codec.opus
          : Codec.mp4a;
      requiredAudioStream = Audio(
        itag: 0,
        audioCodec: codec,
        bitrate: 0,
        duration: song.duration?.inMilliseconds ?? 0,
        loudnessDb: 0,
        url: streamUrl,
        size: 0,
      );
    }

    if (requiredAudioStream == null) {
      _showDownloadSnack(l10nFromPrefs().downloadError2);
      return false;
    }

    final dirPath = settingsScreenController.downloadLocationPath.string;
    final actualDownformat = isNonYouTube
        ? _suggestedExtensionForBackend(backendType, requiredAudioStream.url)
        : (requiredAudioStream.audioCodec.name.contains("mp") ? "m4a" : "opus");
    final RegExp invalidChar =
        RegExp(r'Container.|\/|\\|\"|\<|\>|\*|\?|\:|\!|\[|\]|\¡|\||\%');
    final songTitle = "${song.title.trim()} (${song.artist?.trim()})"
        .replaceAll(invalidChar, "");
    final normalizedExt = actualDownformat.isEmpty ? "m4a" : actualDownformat;
    String filePath = "$dirPath/$songTitle.$normalizedExt";
    printINFO("Downloading filePath: $filePath");
    final totalBytes = requiredAudioStream.size;

    dynamic response;
    try {
      final downloadHeaders = <String, String>{
        // Self-hosted servers authenticate media requests by header now
        // instead of credentials in the url.
        if (isNonYouTube)
          ...await settingsScreenController
              .mediaRequestHeadersFor(requiredAudioStream.url),
        if (!isNonYouTube && totalBytes > 0) "Range": 'bytes=0-$totalBytes',
      };
      response = await _dio.download(requiredAudioStream.url, filePath,
          options: downloadHeaders.isEmpty
              ? null
              : Options(headers: downloadHeaders),
          onReceiveProgress: (count, total) {
        if (total <= 0) return;
        songDownloadingProgress.value = ((count / total) * 100).toInt();
      });
    } catch (e, st) {
      _showDownloadSnack(l10nFromPrefs().downloadError3);
      printWarning(
          '[RECOVERABLE][opId=download.fetchStreamBytes] Network/stream download failed for songId=${song.id}: $e\n$st');
      return false;
    }
    final statusCode = response?.statusCode;
    if (statusCode != null && (statusCode < 200 || statusCode >= 300)) {
      _showDownloadSnack(l10nFromPrefs().downloadError3);
      printINFO("Downloading failed with status code: $statusCode");
      return false;
    }
    final downloadedFile = File(filePath);
    final downloadedFileSize =
        await downloadedFile.exists() ? await downloadedFile.length() : 0;
    if (downloadedFileSize == 0) {
      _showDownloadSnack(l10nFromPrefs().downloadError3);
      printINFO("Downloading failed due to empty file output");
      return false;
    }

    String? year;
    try {
      if (song.extras?['year'] != null) {
        year = song.extras?['year'];
      } else {
        if (song.album != null) {
          final musicServ = Get.find<MusicServices>();
          year = await musicServ.getSongYear(song.id);
        }
      }
    } catch (e, st) {
      printWarning(
          '[RECOVERABLE][opId=download.resolveYear] Failed to resolve year for songId=${song.id}: $e\n$st');
      year = null;
    }

    // Save Thumbnail
    try {
      final thumbnailPath =
          "${settingsScreenController.supportDirPath}/thumbnails/${song.id}.png";
      final thumbnailHeaders = await settingsScreenController
          .mediaRequestHeadersFor(song.artUri!.toString());
      await _dio.downloadUri(
        song.artUri!,
        thumbnailPath,
        options: thumbnailHeaders.isEmpty
            ? null
            : Options(headers: thumbnailHeaders),
      );
    } catch (e, st) {
      printWarning(
          '[RECOVERABLE][opId=download.saveThumbnail] Failed to save thumbnail for songId=${song.id}: $e\n$st');
    }

    song.extras?['url'] = filePath;
    final songJson = MediaItemBuilder.toJson(song);
    final streamInfoJson = requiredAudioStream.toJson();
    streamInfoJson['url'] = filePath;
    // [playbility status, info map]
    songJson["streamInfo"] = [true, streamInfoJson];

    Hive.box(songDownloadsBoxName(currentServerId())).put(song.id, songJson);
    unawaited(reportServerDownload(song, fileSize: downloadedFileSize));
    Get.find<LibrarySongsController>().librarySongsList.add(song);
    printINFO("Downloaded successfully");

    final trackDetails = (song.extras?['trackDetails'])?.split("/");
    final int? trackNumber = int.tryParse(trackDetails?[0] ?? "");

    try {
      if (isNonYouTube || !_isTaggableExtension(normalizedExt)) {
        return true;
      }

      final imageUrl = song.artUri!.toString();
      final coverBytes =
          (await NetworkAssetBundle(Uri.parse(imageUrl)).load(imageUrl))
              .buffer
              .asUint8List();

      final audioFile = await Phonic.fromFileAsync(filePath);

      audioFile.setTag(TitleTag(song.title));
      audioFile.setTag(ArtistTag(song.artist ?? ''));
      audioFile.setTag(AlbumTag(song.album ?? ''));
      audioFile.setTag(AlbumArtistTag(song.artist ?? ''));
      if (song.genre != null && song.genre!.isNotEmpty) {
        audioFile.setTag(GenreTag.single(song.genre!));
      }
      if (year != null) {
        final yearInt = int.tryParse(year);
        if (yearInt != null) audioFile.setTag(YearTag(yearInt));
      }
      if (trackNumber != null) {
        audioFile.setTag(TrackNumberTag(trackNumber));
      }

      final artwork = ArtworkData(
        mimeType: MimeType.png.standardName,
        type: ArtworkType.frontCover,
        dataLoader: () async => coverBytes,
      );
      audioFile.setTag(ArtworkTag(artwork));

      final updatedBytes = await audioFile.encode();
      await File(filePath).writeAsBytes(updatedBytes);
      audioFile.dispose();
    } catch (e) {
      printERROR("$e");
    }
    return true;
  }

  Future<DownloadStorageReport> reconcileServerDownloads() async {
    final settingsScreenController = Get.find<SettingsScreenController>();
    final serverId = currentServerId();
    final box = Hive.box(songDownloadsBoxName(serverId));
    final entries = <dynamic, dynamic>{};
    for (final key in box.keys) {
      entries[key] = box.get(key);
    }
    final songs = entries.values.whereType<Map>().toList();
    final report = inspectDownloadStorage(songs);
    if (settingsScreenController.activeServer?.type != ServerType.doudou) {
      return report;
    }
    final backend = settingsScreenController.currentBackend;
    if (backend is! DoudouServerBackend) return report;
    final deviceId = await backend.currentDeviceId();
    final serverRecords = await backend.downloadRecords(deviceId: deviceId);
    final states = <String, String>{};
    for (final record in serverRecords) {
      final media = record.media;
      states['item:${media.backendItemId}'] = record.state;
      states['backend:${media.backendId}:${media.backendItemId}'] =
          record.state;
      states['media:${media.id}'] = record.state;
    }
    for (final entry in entries.entries) {
      final value = entry.value;
      if (value is! Map) continue;
      final path = downloadedSongPath(value);
      final exists = path != null && File(path).existsSync();
      final desired = exists ? 'complete' : 'missing';
      final size = exists ? await File(path).length() : null;
      final mediaId = value['doudouMediaId']?.toString();
      final backendId = value['doudouBackendId']?.toString();
      final itemId = entry.key.toString();
      String? knownState;
      if (mediaId != null) knownState = states['media:$mediaId'];
      if (knownState == null && backendId != null) {
        knownState = states['backend:$backendId:$itemId'];
      }
      if (knownState == null && mediaId == null && backendId == null) {
        knownState = states['item:$itemId'];
      }
      if (knownState != desired) {
        try {
          await backend.reportDownload(
            Map<String, dynamic>.from(value),
            state: desired,
            fileSize: size,
          );
        } catch (e, st) {
          printWarning(
              '[RECOVERABLE][opId=download.reconcileServerDownload] Failed for songId=${entry.key}: $e\n$st');
        }
      }
    }
    return report;
  }

  Future<int> cleanMissingDownloadRecords() async {
    final box = Hive.box(songDownloadsBoxName(currentServerId()));
    final entries = <dynamic, dynamic>{};
    for (final key in box.keys) {
      entries[key] = box.get(key);
    }
    final missing = missingDownloadKeys(entries);
    for (final key in missing) {
      await box.delete(key);
    }
    return missing.length;
  }

  @visibleForTesting
  Future<void> reportServerDownload(MediaItem song, {int? fileSize}) async {
    try {
      final settingsScreenController = Get.find<SettingsScreenController>();
      if (settingsScreenController.activeServer?.type != ServerType.doudou) {
        return;
      }
      await settingsScreenController.currentBackend.reportDownload(
        MediaItemBuilder.toJson(song),
        state: 'complete',
        fileSize: fileSize,
      );
    } catch (e, st) {
      printWarning(
          '[RECOVERABLE][opId=download.reportServerDownload] Failed to report download for songId=${song.id}: $e\n$st');
    }
  }

  /// Shows a download error snackbar when a UI context exists. Download jobs
  /// run in the background, so Get.context can legitimately be null.
  void _showDownloadSnack(String message) {
    final ctx = Get.context;
    if (ctx == null) return;
    ScaffoldMessenger.of(ctx).showSnackBar(snackbar(ctx, message,
        size: SnackBarSize.BIG,
        duration: const Duration(seconds: 2),
        top: !GetPlatform.isDesktop));
  }

  String _fileExtensionFromUrl(String url) {
    final uri = Uri.tryParse(url);
    final path = uri?.path ?? '';
    final index = path.lastIndexOf('.');
    if (index == -1 || index == path.length - 1) return '';
    final ext = path.substring(index + 1).toLowerCase();
    if (ext == 'view' || ext == 'php' || ext == 'asp' || ext == 'aspx') {
      return '';
    }
    return ext;
  }

  String _suggestedExtensionForBackend(String? backendType, String url) {
    final ext = _fileExtensionFromUrl(url);
    if (ext.isNotEmpty) return ext;
    if (backendType == 'subsonic') return 'mp3';
    if (backendType == 'plex') return 'm4a';
    if (backendType == 'jellyfin') return 'm4a';
    return 'm4a';
  }

  bool _isTaggableExtension(String ext) {
    return ext == 'mp3' || ext == 'm4a' || ext == 'opus' || ext == 'ogg';
  }
}
