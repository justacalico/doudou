import 'package:audio_service/audio_service.dart' show MediaItem;

import '../models/thumbnail.dart';

class PlaylistContent {
  PlaylistContent({required this.title, required this.playlistList});
  final String title;
  final List<Playlist> playlistList;

  factory PlaylistContent.fromJson(Map<dynamic, dynamic> json) =>
      PlaylistContent(
          title: json['title'],
          playlistList: (json['playlists'] as List)
              .map((e) => Playlist.fromJson(e))
              .toList());
  Map<String, dynamic> toJson() => {
        "type": "Playlist Content",
        "title": title,
        "playlists": playlistList.map((e) => e.toJson()).toList()
      };
}

class Playlist {
  Playlist(
      {required this.title,
      required this.playlistId,
      this.description,
      required this.thumbnailUrl,
      this.songCount,
      this.isPipedPlaylist = false,
      this.isCloudPlaylist = true,
      this.isMutable = false});
  final String playlistId;
  String title;
  final bool isPipedPlaylist;
  final String? description;
  String thumbnailUrl;
  final String? songCount;
  final bool isCloudPlaylist;
  final bool isMutable;
  static const thumbPlaceholderUrl = "";

  bool get supportsItemRemoval =>
      isMutable || isPipedPlaylist || !isCloudPlaylist;

  factory Playlist.fromJson(Map<dynamic, dynamic> json) {
    final rawUrl = json["thumbnails"] != null &&
            (json["thumbnails"] as List).isNotEmpty &&
            (json["thumbnails"][0]["url"] ?? "").toString().trim().isNotEmpty
        ? (json["thumbnails"][0]["url"] as String)
        : "";
    return Playlist(
        title: json["title"],
        playlistId: json["playlistId"] ?? json["browseId"],
        thumbnailUrl: rawUrl.isEmpty ? "" : Thumbnail(rawUrl).extraHigh,
        description: json["description"] ?? "Playlist",
        songCount: json['itemCount'],
        isPipedPlaylist: json["isPipedPlaylist"] ?? false,
        isCloudPlaylist: json["isCloudPlaylist"] ?? true,
        isMutable: json["isMutable"] ?? false);
  }

  Map<String, dynamic> toJson() => {
        "title": title,
        "playlistId": playlistId,
        "description": description,
        'thumbnails': [
          {'url': thumbnailUrl}
        ],
        "itemCount": songCount,
        "isPipedPlaylist": isPipedPlaylist,
        "isCloudPlaylist": isCloudPlaylist,
        "isMutable": isMutable
      };

  Playlist copyWith({String? title, String? thumbnailUrl}) {
    return Playlist(
        title: title ?? this.title,
        playlistId: playlistId,
        thumbnailUrl: thumbnailUrl ?? this.thumbnailUrl,
        description: description,
        songCount: songCount,
        isPipedPlaylist: isPipedPlaylist,
        isCloudPlaylist: isCloudPlaylist,
        isMutable: isMutable);
  }

  // Converts this object to a MediaItem object.
  // This is used to display the playlist in Android auto.
  MediaItem toMediaItem() {
    return MediaItem(
        id: playlistId,
        title: title,
        artUri: Uri.parse(thumbnailUrl),
        playable: false);
  }

  set newTitle(String title) {
    this.title = title;
  }
}
