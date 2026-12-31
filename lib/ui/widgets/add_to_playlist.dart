import 'package:audio_service/audio_service.dart';
import '/utils/app_l10n.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:widget_marquee/widget_marquee.dart';

import '../../services/piped_service.dart';
import '../../utils/server_storage.dart';
import '/models/media_item_builder.dart';
import '/models/server.dart';
import '/ui/screens/Settings/settings_screen_controller.dart';
import '/ui/screens/Library/library_controller.dart';
import '/ui/widgets/create_playlist_dialog.dart';
import '../../models/playlist.dart';
import '../../ui/design/doudou_colors.dart';
import 'common_dialog_widget.dart';
import 'snackbar.dart';

class AddToPlaylist extends StatelessWidget {
  const AddToPlaylist(this.songItems, {super.key});
  final List<MediaItem> songItems;

  @override
  Widget build(BuildContext context) {
    final addToPlaylistController = Get.put(AddToPlaylistController());
    final isPipedLinked = Get.find<PipedServices>().isLoggedIn;
    return CommonDialog(
      child: Container(
        height: isPipedLinked ? 400 : 350,
        padding:
            const EdgeInsets.only(top: 20, bottom: 30, left: 20, right: 20),
        child: Stack(
          children: [
            Column(children: [
              Container(
                padding: const EdgeInsets.only(bottom: 10.0, top: 10),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(left: 8.0),
                        child: Marquee(
                          id: "createNewPlaylistx",
                          delay: const Duration(milliseconds: 300),
                          child: Text(
                            context.l10n.addToPlaylist,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(
                      width: 10,
                    ),
                    InkWell(
                      onTap: () => Navigator.of(context).pop(),
                      child: Padding(
                        padding: const EdgeInsets.only(right: 8.0),
                        child: Icon(Icons.close,
                            color: context.doudouColors.textSecondary),
                      ),
                    ),
                    InkWell(
                      child: Icon(Icons.playlist_add,
                          color: context.doudouColors.textSecondary),
                      onTap: () {
                        Navigator.of(context).pop();
                        showDialog(
                          context: context,
                          builder: (context) => CreateNRenamePlaylistPopup(
                              isCreateNadd: true, songItems: songItems),
                        );
                      },
                    )
                  ],
                ),
              ),
              if (isPipedLinked)
                Obx(
                  () => RadioGroup<String>(
                    groupValue: addToPlaylistController.playlistType.value,
                    onChanged: addToPlaylistController.changePlaylistType,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Radio<String>(value: "piped"),
                            Text(context.l10n.piped),
                          ],
                        ),
                        const SizedBox(
                          width: 15,
                        ),
                        Row(
                          children: [
                            const Radio<String>(value: "local"),
                            Text(context.l10n.local),
                          ],
                        )
                      ],
                    ),
                  ),
                ),
              SizedBox(
                height: 250,
                child: Obx(
                  () => addToPlaylistController.playlists.isNotEmpty
                      ? ListView.builder(
                          itemCount: addToPlaylistController.playlists.length,
                          itemBuilder: (context, index) => ListTile(
                            leading: Icon(Icons.playlist_play,
                                color: context.doudouColors.textSecondary),
                            title: Text(
                              (addToPlaylistController.playlists[index]).title,
                              style: Theme.of(context)
                                  .textTheme
                                  .bodyMedium
                                  ?.copyWith(
                                    color: context.doudouColors.textPrimary,
                                  ),
                            ),
                            onTap: () {
                              addToPlaylistController
                                  .addSongsToPlaylist(
                                      songItems,
                                      (addToPlaylistController.playlists[index])
                                          .playlistId,
                                      context)
                                  .then((value) {
                                if (!context.mounted) return;
                                if (value) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                      snackbar(context,
                                          context.l10n.songAddedToPlaylistAlert,
                                          size: SnackBarSize.MEDIUM));
                                  Navigator.of(context).pop();
                                } else {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                      snackbar(context,
                                          context.l10n.songAlreadyExists,
                                          size: SnackBarSize.MEDIUM));
                                  Navigator.of(context).pop();
                                }
                              });
                            },
                          ),
                        )
                      : Center(
                          child: Text(
                            context.l10n.noLibPlaylist,
                            style: TextStyle(
                                color: Theme.of(context)
                                    .textTheme
                                    .bodyMedium
                                    ?.color),
                          ),
                        ),
                ),
              )
            ]),
            Obx(() => (addToPlaylistController.additionInProgress.isTrue &&
                    isPipedLinked)
                ? const Positioned(
                    top: 60,
                    right: 8,
                    child: SizedBox(
                        height: 15,
                        width: 15,
                        child: CircularProgressIndicator(
                          backgroundColor: Colors.transparent,
                          strokeWidth: 2,
                        )),
                  )
                : const SizedBox.shrink()),
          ],
        ),
      ),
    );
  }
}

class AddToPlaylistController extends GetxController {
  final RxList<Playlist> playlists = RxList();
  final playlistType = "local".obs;
  final additionInProgress = false.obs;
  List<Playlist> localPlaylists = [];
  List<Playlist> pipedPlaylists = [];
  AddToPlaylistController() {
    _getAllPlaylist();
  }

  Future<void> _getAllPlaylist() async {
    final settings = Get.find<SettingsScreenController>();
    final activeServer = settings.activeServer;
    final isYouTube = activeServer?.type == ServerType.youtubeMusic;

    if (!isYouTube) {
      if (Get.isRegistered<LibraryPlaylistsController>()) {
        final list = Get.find<LibraryPlaylistsController>()
            .libraryPlaylists
            .where((p) =>
                !Get.find<LibraryPlaylistsController>()
                    .initPlst
                    .any((init) => init.playlistId == p.playlistId) &&
                !p.isPipedPlaylist)
            .toList();
        playlists.value = list;
      } else {
        final box =
            await Hive.openBox(libraryPlaylistsCacheBoxName(currentServerId()));
        playlists.value = box.values
            .map((e) => Playlist.fromJson(Map<dynamic, dynamic>.from(e)))
            .where((p) => !p.isPipedPlaylist)
            .toList();
      }
    } else {
      final plstsBox = await Hive.openBox("LibraryPlaylists");
      final prefix = 's_${currentServerId()}_';
      final serverKeys = plstsBox.keys
          .where((k) => k is String && k.toString().startsWith(prefix))
          .toList();
      playlists.value = serverKeys
          .map((k) => plstsBox.get(k.toString()))
          .whereType<Map>()
          .map((e) => Playlist.fromJson(Map<dynamic, dynamic>.from(e)))
          .where((e) => !e.isPipedPlaylist)
          .toList();
    }

    localPlaylists = playlists.toList();
    final res = await Get.find<PipedServices>().getAllPlaylists();
    if (res.code == 1) {
      pipedPlaylists = res.response
          .map((item) => Playlist(
                title: item['name'],
                playlistId: item['id'],
                description: "Piped Playlist",
                thumbnailUrl: item['thumbnail'],
                isPipedPlaylist: true,
              ))
          .whereType<Playlist>()
          .toList();
    }
  }

  void changePlaylistType(val) {
    playlistType.value = val;
    playlists.value = val == "piped" ? pipedPlaylists : localPlaylists;
  }

  Future<bool> addSongsToPlaylist(
      List<MediaItem> songs, String playlistId, BuildContext context) async {
    additionInProgress.value = true;

    // Check if this is a cloud playlist from a non-YouTube backend
    final playlist =
        playlists.firstWhereOrNull((p) => p.playlistId == playlistId);
    final settings = Get.find<SettingsScreenController>();
    final activeServer = settings.activeServer;
    final isNonYouTube =
        activeServer != null && activeServer.type != ServerType.youtubeMusic;

    if (playlist != null && playlist.isCloudPlaylist && isNonYouTube) {
      final backend = settings.currentBackend;
      final songIds = songs.map((e) => e.id).toList();
      final ok = await backend.addToPlaylist(playlistId, songIds);
      additionInProgress.value = false;
      return ok;
    }

    if (playlistType.value == "local") {
      final plstBox = await Hive.openBox(playlistSongsBoxName(playlistId));
      final playlistSongIds = plstBox.values
          .whereType<Map>()
          .map((item) => item['videoId'])
          .toSet();
      var added = 0;
      for (MediaItem element in songs) {
        if (!playlistSongIds.contains(element.id)) {
          await plstBox.add(MediaItemBuilder.toJson(element));
          playlistSongIds.add(element.id);
          added++;
        }
      }
      await plstBox.close();
      additionInProgress.value = false;
      return added > 0;
    } else {
      final videosId = songs.map((e) => e.id).toList();
      final res =
          await Get.find<PipedServices>().addToPlaylist(playlistId, videosId);
      additionInProgress.value = false;
      return (res.code == 1);
    }
  }

  // Future<bool> addSongToPlaylist(
  //     MediaItem song, String playlistId, BuildContext context) async {
  //   if (playlistType.value == "local") {
  //     final plstBox = await Hive.openBox(playlistId);
  //     if (!plstBox.containsKey(song.id)) {
  //       plstBox.put(song.id, MediaItemBuilder.toJson(song));
  //       plstBox.close();
  //       return true;
  //     } else {
  //       plstBox.close();
  //       return false;
  //     }
  //   } else {
  //     additionInProgress.value = true;

  //     final res =
  //         await Get.find<PipedServices>().addToPlaylist(playlistId, song.id);
  //     additionInProgress.value = false;
  //     return (res.code == 1);
  //   }
  // }
}
