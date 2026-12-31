import 'dart:convert';
import '/utils/app_l10n.dart';
import 'dart:io';
import 'dart:typed_data';
import '/l10n/app_localizations.dart';
import 'package:audio_service/audio_service.dart' show MediaItem;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:doudou/models/thumbnail.dart';
import 'package:doudou/services/export_service.dart';
import 'package:doudou/services/permission_service.dart';
import 'package:doudou/services/library_sync_service.dart';
import 'package:doudou/ui/widgets/snackbar.dart';
import 'package:doudou/utils/helper.dart';
import 'package:hive/hive.dart';
import 'package:path_provider/path_provider.dart' as path_provider;

import '../../../base_class/playlist_album_screen_con_base.dart';
import '../../../mixins/additional_operation_mixin.dart';
import '../../../models/album.dart' show Album;
import '../../../models/media_item_builder.dart';
import '../../../models/playlist.dart';
import '../../../services/music_service.dart';
import '../../../services/piped_service.dart';
import '../Home/home_screen_controller.dart';
import '../Library/library_controller.dart';
import '../Settings/settings_screen_controller.dart';
import '/models/server.dart';
import '/utils/server_storage.dart';

class PlaylistScreenController extends PlaylistAlbumScreenControllerBase
    with AdditionalOperationMixin, GetSingleTickerProviderStateMixin {
  final MusicServices _musicServices = Get.find<MusicServices>();
  final playlist = Playlist(
    title: "",
    playlistId: "",
    thumbnailUrl: Playlist.thumbPlaceholderUrl,
  ).obs;
  final isDefaultPlaylist = false.obs;

  // Add this RxBool to track export progress
  final isExporting = false.obs;
  final exportProgress = 0.0.obs;

  String generatedYtmPlaylistUrl = '';

  // Title animation

  late AnimationController _animationController;
  late Animation<double> _scaleAnimation;
  late Animation<double> _heightAnimation;

  AnimationController get animationController => _animationController;
  Animation<double> get scaleAnimation => _scaleAnimation;
  Animation<double> get heightAnimation => _heightAnimation;
  @override
  void onInit() {
    super.onInit();
    _animationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 400),
    );

    _scaleAnimation =
        Tween<double>(begin: 0, end: 1.0).animate(animationController);

    _heightAnimation = Tween<double>(begin: 10.0, end: 75.0).animate(
        CurvedAnimation(
            parent: animationController, curve: Curves.easeOutBack));

    final args = Get.arguments as List;
    final Playlist? playlist = args[0];
    final playlistId = args[1];
    fetchPlaylistDetails(playlist, playlistId);
    Future.delayed(const Duration(milliseconds: 200),
        () => Get.find<HomeScreenController>().whenHomeScreenOnTop());
  }

  ///Fetches playlist details from the service
  @override
  Future<void> fetchPlaylistDetails(
      Playlist? playlist_, String playlistId) async {
    final isIdOnly = playlist_ == null;
    final isPipedPlaylist = playlist_?.isPipedPlaylist ?? false;
    isDefaultPlaylist.value = (playlistId == "SongDownloads" ||
        playlistId == "SongsCache" ||
        playlistId == "LIBRP" ||
        playlistId == "LIBFAV");
    isContentFetched.value = false;

    final settings = Get.find<SettingsScreenController>();
    if ((playlistId == 'LIBFAV' || playlistId == 'LIBRP') &&
        settings.activeServer?.type == ServerType.doudou) {
      if (!isIdOnly) {
        playlist.value = playlist_;
        _animationController.forward();
      }
      try {
        await _fetchServerActivityPlaylist(playlistId);
      } catch (e) {
        printERROR("Error fetching server library playlist: $e");
      }
      isContentFetched.value = true;

      Future.delayed(
          const Duration(seconds: 1), () => _updatePlaylistThumbSongBased());

      return;
    }

    if (!isIdOnly && !playlist_.isCloudPlaylist) {
      playlist.value = playlist_;
      _animationController.forward();
      await fetchSongsfromDatabase(playlistSongsBoxName(playlistId));
      isContentFetched.value = true;

      Future.delayed(
          const Duration(seconds: 1), () => _updatePlaylistThumbSongBased());

      return;
    }

    if (!isIdOnly) {
      playlist.value = playlist_;
      _animationController.forward();
    }

    try {
      if (await checkIfAddedToLibrary(playlistId)) {
        final songsBox = await Hive.openBox(playlistSongsBoxName(playlistId));
        if (songsBox.values.isEmpty) {
          await _fetchSongOnline(playlistId, isIdOnly, isPipedPlaylist);
          await updateSongsIntoDb();
        } else {
          await fetchSongsfromDatabase(playlistSongsBoxName(playlistId));
        }
      } else {
        await _fetchSongOnline(playlistId, isIdOnly, isPipedPlaylist);
      }
      isContentFetched.value = true;
    } catch (e) {
      final settings = Get.find<SettingsScreenController>();
      if (settings.activeServer?.type != ServerType.youtubeMusic &&
          Get.isRegistered<LibrarySyncService>()) {
        final cached = await Get.find<LibrarySyncService>()
            .getCachedPlaylistSongs(currentServerId(), playlistId);
        if (cached != null) {
          songList.value = cached;
          await checkDownloadStatus();
          isContentFetched.value = true;
          return;
        }
      }
      printERROR("Error fetching playlist details: $e");
      isContentFetched.value = true;
    }
  }

  Future<void> _fetchServerActivityPlaylist(String playlistId) async {
    final settings = Get.find<SettingsScreenController>();
    final sync = Get.find<LibrarySyncService>();
    try {
      final tracks = playlistId == 'LIBFAV'
          ? await settings.currentBackend.getFavoriteSongs()
          : await settings.currentBackend.getHistorySongs();
      songList.value = tracks
          .map<MediaItem?>((item) => MediaItemBuilder.fromJson(item))
          .whereType<MediaItem>()
          .toList();
      await sync.cachePlaylistSongs(
          currentServerId(), playlistId, songList.toList());
    } catch (_) {
      final cached =
          await sync.getCachedPlaylistSongs(currentServerId(), playlistId);
      if (cached == null) rethrow;
      songList.value = cached;
    }
    await checkDownloadStatus();
  }

  Future<void> _fetchSongOnline(
      String id, bool isIdOnly, bool isPipedPlaylist) async {
    if (isPipedPlaylist) {
      songList.value = (await Get.find<PipedServices>().getPlaylistSongs(id));
      await checkDownloadStatus();
      return;
    }
    final settings = Get.find<SettingsScreenController>();
    final server = settings.activeServer;
    final isYouTube = server?.type == ServerType.youtubeMusic;

    if (isYouTube) {
      final content =
          await _musicServices.getPlaylistOrAlbumSongs(playlistId: id);

      if (isIdOnly) {
        content['playlistId'] = id;
        playlist.value = Playlist.fromJson(content);
        _animationController.forward();
      }
      songList.value = List<MediaItem>.from(content['tracks']);
      await checkDownloadStatus();
      return;
    }

    final backend = settings.currentBackend;
    final content = await backend.getPlaylistOrAlbumSongs(playlistId: id);
    final tracks = (content['tracks'] as List?) ?? [];
    songList.value = tracks
        .map<MediaItem?>((item) => MediaItemBuilder.fromJson(item))
        .whereType<MediaItem>()
        .toList();
    if (Get.isRegistered<LibrarySyncService>()) {
      await Get.find<LibrarySyncService>()
          .cachePlaylistSongs(currentServerId(), id, songList.toList());
    }
    await checkDownloadStatus();
  }

  @override
  void syncPlaylistSongs() {
    _fetchSongOnline(playlist.value.playlistId, false, false).then((value) {
      updateSongsIntoDb();
      isContentFetched.value = true;
    });
  }

  @override
  Future<bool> checkIfAddedToLibrary(String id) async {
    final settings = Get.find<SettingsScreenController>();
    if (settings.activeServer?.type != ServerType.youtubeMusic) {
      isAddedToLibrary.value = false;
      return false;
    }

    if (id == "LIBFAV" ||
        id == "LIBRP" ||
        id == "SongDownloads" ||
        id == "SongsCache") {
      isAddedToLibrary.value = true;
      return true;
    }
    final box = await Hive.openBox("LibraryPlaylists");
    final key = libraryPlaylistKey(currentServerId(), id);
    isAddedToLibrary.value = box.containsKey(key);
    if (isAddedToLibrary.value) {
      playlist.value =
          Playlist.fromJson(Map<dynamic, dynamic>.from(box.get(key) as Map));
    }
    await box.close();
    return isAddedToLibrary.value;
  }

  @override
  Future<bool> addNremoveFromLibrary(dynamic content, {bool add = true}) async {
    final settings = Get.find<SettingsScreenController>();
    if (settings.activeServer?.type != ServerType.youtubeMusic) {
      isAddedToLibrary.value = false;
      return false;
    }

    try {
      if (content.isPipedPlaylist && !add) {
        //remove piped playlist from lib
        final res =
            await Get.find<PipedServices>().deletePlaylist(content.playlistId);
        Get.find<LibraryPlaylistsController>().syncPipedPlaylist();
        return (res.code == 1);
      } else {
        final box = await Hive.openBox("LibraryPlaylists");
        final id = content.playlistId;
        final key = libraryPlaylistKey(currentServerId(), id);
        if (add) {
          box.put(key, content.toJson());
          updateSongsIntoDb();
        } else {
          box.delete(key);
          if (id != "LIBFAV" && id != "LIBRP") {
            final songsBox = await Hive.openBox(playlistSongsBoxName(id));
            songsBox.deleteFromDisk();
          }
        }
        isAddedToLibrary.value = add;
      }
      Get.find<LibraryPlaylistsController>().refreshLib();
      if (!content.isCloudPlaylist && !add && content.playlistId != "LIBFAV") {
        final plstbox =
            await Hive.openBox(playlistSongsBoxName(content.playlistId));
        plstbox.deleteFromDisk();
      }
      return true;
    } catch (e) {
      return false;
    }
  }

  @override
  Future<void> updateSongsIntoDb() async {
    final songsBox =
        await Hive.openBox(playlistSongsBoxName(playlist.value.playlistId));
    await songsBox.clear();
    final songListCopy = songList.toList();
    for (int i = 0; i < songListCopy.length; i++) {
      await songsBox.put(i, MediaItemBuilder.toJson(songListCopy[i]));
    }
    if (playlist.value.playlistId != "SongDownloads") await songsBox.close();

    // Update the playlist thumbnail based on the first song's thumbnail
    _updatePlaylistThumbSongBased();
  }

  @override
  Future<void> deleteMultipleSongs(List<MediaItem> songs) async {
    final id = playlist.value.playlistId;
    final isoffline = id == "SongsCache" || id == "SongDownloads";

    final box_ = await Hive.openBox(playlistSongsBoxName(id));
    for (MediaItem element in songs) {
      final index = box_.values
          .toList()
          .indexWhere((ele) => ele['videoId'] == element.id);
      await box_.deleteAt(index);

      if (isoffline) {
        await Get.find<LibrarySongsController>()
            .removeSong(element, id == "SongDownloads");
      }

      songList.removeWhere((song) => song.id == element.id);
    }
    if (!isoffline) await box_.close();

    // Update the playlist thumbnail based on the first song's thumbnail
    _updatePlaylistThumbSongBased();
  }

  void addNRemoveItemsinList(MediaItem? item,
      {required String action, int? index}) {
    if (action == 'add') {
      if (tempListContainer.isNotEmpty) {
        index != null
            ? tempListContainer.insert(index, item!)
            : tempListContainer.add(item!);
        return;
      }
      index != null ? songList.insert(index, item!) : songList.add(item!);
    } else {
      if (tempListContainer.isNotEmpty) {
        index != null
            ? tempListContainer.removeAt(index)
            : tempListContainer.remove(item);
      }
      index != null ? songList.removeAt(index) : songList.remove(item);
    }

    // update the playlist thumbnail based on the first song's thumbnail
    _updatePlaylistThumbSongBased();
  }

  @override
  void fetchAlbumDetails(
      Album? album_, String albumId) {} // Not used in this class

  /// This function updates the local playlist thumbnail based on the first song's thumbnail
  void _updatePlaylistThumbSongBased() {
    final currentPlaylist = playlist.value;

    if (isDefaultPlaylist.isTrue || currentPlaylist.isCloudPlaylist) {
      return;
    }

    Playlist updatedplaylist;
    if (songList.isNotEmpty) {
      updatedplaylist =
          currentPlaylist.copyWith(thumbnailUrl: songList[0].artUri.toString());
    } else {
      updatedplaylist =
          currentPlaylist.copyWith(thumbnailUrl: Playlist.thumbPlaceholderUrl);
    }

    // Check if the thumbnail URL is the same as the current one
    // If it is, no need to update the playlist
    if (Thumbnail(currentPlaylist.thumbnailUrl).extraHigh ==
        Thumbnail(updatedplaylist.thumbnailUrl).extraHigh) {
      return;
    }

    // Update the playlist thumbnail URL
    playlist.value = updatedplaylist;
    Get.find<LibraryPlaylistsController>()
        .updatePlaylistIntoDb(updatedplaylist);
  }

  @override
  void onClose() {
    tempListContainer.clear();
    _animationController.dispose();
    Get.find<HomeScreenController>().whenHomeScreenOnTop();
    super.onClose();
  }

  Future<void> exportPlaylistToJson(BuildContext context) async {
    final l10n = context.l10n;
    if (!await PermissionService.getExtStoragePermission()) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(snackbar(
            context, l10n.permissionDenied,
            size: SnackBarSize.MEDIUM));
      }
      return;
    }

    try {
      isExporting.value = true;
      exportProgress.value = 0.1;

      // Show progress dialog
      if (context.mounted) {
        _showProgressDialog(context, l10n.exportingPlaylist);
      }

      exportProgress.value = 0.2;

      final info = await PackageInfo.fromPlatform();
      final playlistData = {
        "playlistInfo": playlist.value.toJson(),
        "songs": songList.map((song) => MediaItemBuilder.toJson(song)).toList(),
        "exportDate": DateTime.now().toIso8601String(),
        "appVersion": info.version,
      };
      exportProgress.value = 0.5;

      // Generate filename with playlist name
      final sanitizedName =
          playlist.value.title.replaceAll(RegExp(r'[^\w\s]+'), '_');

      if (Platform.isAndroid || Platform.isIOS) {
        // The system save dialog lets the user pick where the file goes.
        final saved = await _saveMobileExport(l10n, "$sanitizedName.json",
            const ['json'], jsonEncode(playlistData));
        exportProgress.value = 1.0;
        if (Get.isDialogOpen ?? false) {
          Get.back();
        }
        if (saved != null && context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(snackbar(context,
              "${l10n.playlistExportedMsg}: ${ExportService.locationLabel(saved)}",
              size: SnackBarSize.MEDIUM));
        }
        return;
      }

      // Get appropriate directory based on platform
      final Directory exportDir = await _getExportDirectory();

      // Find available filename with incremental suffix if needed
      String filename = "$sanitizedName.json";
      String filePath = "${exportDir.path}/$filename";
      File file = File(filePath);

      int counter = 1;
      while (await file.exists()) {
        filename = "${sanitizedName}_$counter.json";
        filePath = "${exportDir.path}/$filename";
        file = File(filePath);
        counter++;
      }

      exportProgress.value = 0.7;

      // Write JSON to file
      await file.writeAsString(jsonEncode(playlistData));
      exportProgress.value = 1.0;

      // Close progress dialog if it's still open
      if (Get.isDialogOpen ?? false) {
        Get.back();
      }

      // Show success message with platform-specific path info
      String locationMsg = _getLocationMessage(exportDir.path);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(snackbar(
            context, "${l10n.playlistExportedMsg}: $locationMsg",
            size: SnackBarSize.MEDIUM));
      }
    } catch (e) {
      // Close progress dialog if it's still open
      if (Get.isDialogOpen ?? false) {
        Get.back();
      }

      printERROR("Error exporting playlist: $e");

      String errorMsg = l10n.exportError;
      if (e is FileSystemException) {
        if (e.osError?.errorCode == 13) {
          errorMsg = l10n.exportErrorPermission;
        } else if (e.osError?.errorCode == 28) {
          errorMsg = l10n.exportErrorStorage;
        }
      } else if (e is FormatException) {
        errorMsg = l10n.exportErrorFormat;
      }

      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            snackbar(context, errorMsg, size: SnackBarSize.MEDIUM));
      }
    } finally {
      isExporting.value = false;
      exportProgress.value = 0.0;
    }
  }

  Future<void> exportPlaylistToCsv(BuildContext context) async {
    final l10n = context.l10n;
    if (!await PermissionService.getExtStoragePermission()) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(snackbar(
            context, l10n.permissionDenied,
            size: SnackBarSize.MEDIUM));
      }
      return;
    }

    try {
      isExporting.value = true;
      exportProgress.value = 0.1;

      // Show progress dialog
      if (context.mounted) {
        _showProgressDialog(context, l10n.exportingPlaylist);
      }

      exportProgress.value = 0.2;

      // Build CSV content
      final csvContent = _generateCsvContent();
      exportProgress.value = 0.5;

      // Generate filename with playlist name
      final sanitizedName =
          playlist.value.title.replaceAll(RegExp(r'[^\w\s]+'), '_');

      if (Platform.isAndroid || Platform.isIOS) {
        // The system save dialog lets the user pick where the file goes.
        final saved = await _saveMobileExport(
            l10n, "$sanitizedName.csv", const ['csv'], csvContent);
        exportProgress.value = 1.0;
        if (Get.isDialogOpen ?? false) {
          Get.back();
        }
        if (saved != null && context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(snackbar(context,
              "${l10n.playlistExportedMsg}: ${ExportService.locationLabel(saved)}",
              size: SnackBarSize.MEDIUM));
        }
        return;
      }

      // Get appropriate directory based on platform
      final Directory exportDir = await _getExportDirectory();

      // Find available filename with incremental suffix if needed
      String filename = "$sanitizedName.csv";
      String filePath = "${exportDir.path}/$filename";
      File file = File(filePath);

      int counter = 1;
      while (await file.exists()) {
        filename = "${sanitizedName}_$counter.csv";
        filePath = "${exportDir.path}/$filename";
        file = File(filePath);
        counter++;
      }

      exportProgress.value = 0.7;

      // Write CSV to file
      await file.writeAsString(csvContent);
      exportProgress.value = 1.0;

      // Close progress dialog if it's still open
      if (Get.isDialogOpen ?? false) {
        Get.back();
      }

      // Show success message with platform-specific path info
      String locationMsg = _getLocationMessage(exportDir.path);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(snackbar(
            context, "${l10n.playlistExportedMsg}: $locationMsg",
            size: SnackBarSize.MEDIUM));
      }
    } catch (e) {
      // Close progress dialog if it's still open
      if (Get.isDialogOpen ?? false) {
        Get.back();
      }

      printERROR("Error exporting playlist to CSV: $e");

      String errorMsg = l10n.exportError;
      if (e is FileSystemException) {
        if (e.osError?.errorCode == 13) {
          errorMsg = l10n.exportErrorPermission;
        } else if (e.osError?.errorCode == 28) {
          errorMsg = l10n.exportErrorStorage;
        }
      } else if (e is FormatException) {
        errorMsg = l10n.exportErrorFormat;
      }

      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            snackbar(context, errorMsg, size: SnackBarSize.MEDIUM));
      }
    } finally {
      isExporting.value = false;
      exportProgress.value = 0.0;
    }
  }

  String _generateCsvContent() {
    final buffer = StringBuffer();

    // CSV Header
    buffer.writeln(
        'PlaylistBrowseId,PlaylistName,MediaId,Title,Artists,Duration,ThumbnailUrl,AlbumId,AlbumTitle,ArtistIds');

    // CSV Rows - one for each song
    for (final song in songList) {
      // Keep playlistBrowseId blank for offline/piped playlists
      final playlistBrowseId =
          (!playlist.value.isCloudPlaylist || playlist.value.isPipedPlaylist)
              ? ''
              : _escapeCsvField(playlist.value.playlistId);
      final playlistName = _escapeCsvField(playlist.value.title);
      final mediaId = _escapeCsvField(song.id);
      final title = _escapeCsvField(song.title);

      // Extract artists as comma-separated string
      final artistsList = song.extras?['artists'] as List?;
      final artists = artistsList != null
          ? _escapeCsvField(artistsList.map((a) => a['name']).join(', '))
          : '';

      // Format duration as HH:MM:SS or MM:SS
      final duration =
          song.duration != null ? _formatDuration(song.duration!) : '';

      final thumbnailUrl = _escapeCsvField(song.artUri.toString());

      // Extract album information
      final albumData = song.extras?['album'] as Map?;
      final albumId =
          albumData != null ? _escapeCsvField(albumData['id'] ?? '') : '';
      final albumTitle =
          albumData != null ? _escapeCsvField(albumData['name'] ?? '') : '';

      // Extract all artist IDs (comma-separated)
      final artistIds = artistsList != null && artistsList.isNotEmpty
          ? _escapeCsvField(artistsList.map((a) => a['id'] ?? '').join(','))
          : '';

      buffer.writeln(
          '$playlistBrowseId,$playlistName,$mediaId,$title,$artists,$duration,$thumbnailUrl,$albumId,$albumTitle,$artistIds');
    }

    return buffer.toString();
  }

  String _escapeCsvField(String field) {
    // Escape double quotes by doubling them
    String escaped = field.replaceAll('"', '""');

    // If field contains comma, newline, or double quote, wrap in quotes
    if (escaped.contains(',') ||
        escaped.contains('\n') ||
        escaped.contains('"')) {
      escaped = '"$escaped"';
    }

    return escaped;
  }

  String _formatDuration(Duration duration) {
    final hours = duration.inHours;
    final minutes = duration.inMinutes.remainder(60);
    final seconds = duration.inSeconds.remainder(60);

    if (hours > 0) {
      return '${hours.toString().padLeft(2, '0')}:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
    } else {
      return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
    }
  }

  // Saves [content] through the system save dialog on Android/iOS so the user
  // picks the destination. Returns the saved file path/URI, or null when the
  // user cancels.
  Future<String?> _saveMobileExport(AppLocalizations l10n, String filename,
      List<String> allowedExtensions, String content) {
    return FilePicker.platform.saveFile(
      dialogTitle: l10n.exportPlaylist,
      fileName: filename,
      type: FileType.custom,
      allowedExtensions: allowedExtensions,
      bytes: Uint8List.fromList(utf8.encode(content)),
    );
  }

  // Helper method to get the appropriate export directory for each platform
  Future<Directory> _getExportDirectory() async {
    Directory directory;
    const appFolderName = "Doudou";

    try {
      if (Platform.isAndroid) {
        // Android: use app documents directory to comply with scoped storage
        final appDocDir =
            await path_provider.getApplicationDocumentsDirectory();
        directory = Directory('${appDocDir.path}/$appFolderName');
      } else if (Platform.isIOS) {
        // iOS: use Documents directory
        final docDir = await path_provider.getApplicationDocumentsDirectory();
        directory = Directory('${docDir.path}/$appFolderName');
      } else if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
        // Desktop platforms: use Downloads folder in user's home directory
        final homeDir = Platform.environment['HOME'] ??
            Platform.environment['USERPROFILE'] ??
            '.';
        directory = Directory('$homeDir/Downloads/$appFolderName');
      } else {
        // Fallback: use temporary directory
        final tempDir = await path_provider.getTemporaryDirectory();
        directory = Directory('${tempDir.path}/$appFolderName');
      }

      // Create directory if it doesn't exist
      if (!await directory.exists()) {
        await directory.create(recursive: true);
      }

      return directory;
    } catch (e) {
      // Fallback to app's documents directory if any error occurs
      final appDocDir = await path_provider.getApplicationDocumentsDirectory();
      directory = Directory('${appDocDir.path}/$appFolderName');
      if (!await directory.exists()) {
        await directory.create(recursive: true);
      }
      return directory;
    }
  }

  // Helper method to get a user-friendly location message
  String _getLocationMessage(String path) {
    final l10n = l10nFromPrefs();
    if (Platform.isAndroid) {
      return l10n.locationAppDocuments;
    } else if (Platform.isIOS) {
      return l10n.locationFilesApp;
    } else if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      return l10n.locationDownloads;
    } else {
      return path.split('/').last;
    }
  }

  // Helper method to show progress dialog
  void _showProgressDialog(BuildContext context, String title) {
    Get.dialog(
      AlertDialog(
        backgroundColor: Theme.of(context).cardColor,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(15),
        ),
        title: Text(
          title,
          style: Theme.of(context).textTheme.titleLarge,
        ),
        content: Obx(() => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                LinearProgressIndicator(
                  value: exportProgress.value,
                  backgroundColor:
                      Theme.of(context).colorScheme.surfaceContainerHighest,
                  valueColor: AlwaysStoppedAnimation<Color>(
                    Theme.of(context).colorScheme.secondary,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  "${(exportProgress.value * 100).toInt()}%",
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ],
            )),
      ),
      barrierDismissible: false,
    );
  }
}
