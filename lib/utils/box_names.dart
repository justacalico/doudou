/// Pure naming helpers for the per-server Hive boxes.
library;

String libFavBoxName(int serverId) =>
    serverId == 0 ? 'LIBFAV' : 'LIBFAV_s_$serverId';

String libraryArtistsBoxName(int serverId) =>
    serverId == 0 ? 'LibraryArtists' : 'LibraryArtists_s_$serverId';

String libraryAlbumsBoxName(int serverId) =>
    serverId == 0 ? 'LibraryAlbums' : 'LibraryAlbums_s_$serverId';

String libraryPlaylistKey(int serverId, String playlistId) =>
    's_${serverId}_$playlistId';

String recentlyPlayedBoxName(int serverId) =>
    serverId == 0 ? 'LIBRP' : 'LIBRP_s_$serverId';

String homeScreenDataBoxName(int serverId) =>
    serverId == 0 ? 'homeScreenData' : 'homeScreenData_s_$serverId';

String prevSessionDataBoxName(int serverId) =>
    serverId == 0 ? 'prevSessionData' : 'prevSessionData_s_$serverId';

String searchQueryBoxName(int serverId) =>
    serverId == 0 ? 'searchQuery' : 'searchQuery_s_$serverId';

String blacklistedPlaylistBoxName(int serverId) =>
    serverId == 0 ? 'blacklistedPlaylist' : 'blacklistedPlaylist_s_$serverId';

String librarySongsCacheBoxName(int serverId) =>
    serverId == 0 ? 'LibrarySongsCache' : 'LibrarySongsCache_s_$serverId';

String libraryPlaylistsCacheBoxName(int serverId) => serverId == 0
    ? 'LibraryPlaylistsCache'
    : 'LibraryPlaylistsCache_s_$serverId';

String libraryAlbumsCacheBoxName(int serverId) =>
    serverId == 0 ? 'LibraryAlbumsCache' : 'LibraryAlbumsCache_s_$serverId';

String libraryArtistsCacheBoxName(int serverId) =>
    serverId == 0 ? 'LibraryArtistsCache' : 'LibraryArtistsCache_s_$serverId';

String librarySyncMetaBoxName(int serverId) =>
    serverId == 0 ? 'LibrarySyncMeta' : 'LibrarySyncMeta_s_$serverId';

String songsCacheBoxName(int serverId) =>
    serverId == 0 ? 'SongsCache' : 'SongsCache_s_$serverId';

String songDownloadsBoxName(int serverId) =>
    serverId == 0 ? 'SongDownloads' : 'SongDownloads_s_$serverId';

String songsUrlCacheBoxName(int serverId) =>
    serverId == 0 ? 'SongsUrlCache' : 'SongsUrlCache_s_$serverId';

/// Box holding the songs of a built-in library playlist (LIBRP, LIBFAV,
/// SongsCache or SongDownloads), or null for any other playlist id.
String? builtinPlaylistSongsBoxName(int serverId, String playlistId) =>
    switch (playlistId) {
      'LIBFAV' => libFavBoxName(serverId),
      'LIBRP' => recentlyPlayedBoxName(serverId),
      'SongsCache' => songsCacheBoxName(serverId),
      'SongDownloads' => songDownloadsBoxName(serverId),
      _ => null,
    };

/// Whether a hive file in the db directory belongs to the given server's
/// per-server boxes. The server id 0 legacy boxes have no suffix and are
/// never matched, since only real servers (timestamp ids) use the suffix.
bool hiveFileBelongsToServer(String fileName, int serverId) =>
    fileName.endsWith('_s_$serverId.hive') ||
    fileName.startsWith('s_${serverId}_playlist_songs_');
