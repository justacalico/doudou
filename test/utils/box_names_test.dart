import 'package:doudou/utils/box_names.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('hiveFileBelongsToServer', () {
    test('matches per-server suffixed boxes', () {
      expect(hiveFileBelongsToServer('LIBFAV_s_111.hive', 111), isTrue);
      expect(hiveFileBelongsToServer('LibrarySongsCache_s_111.hive', 111), isTrue);
      expect(hiveFileBelongsToServer('SongDownloads_s_111.hive', 111), isTrue);
    });

    test('matches per-server playlist songs cache boxes', () {
      expect(
          hiveFileBelongsToServer('s_111_playlist_songs_abc.hive', 111), isTrue);
    });

    test('does not match other servers boxes', () {
      expect(hiveFileBelongsToServer('LIBFAV_s_222.hive', 111), isFalse);
      expect(
          hiveFileBelongsToServer('s_222_playlist_songs_abc.hive', 111), isFalse);
    });

    test('does not confuse id prefixes', () {
      expect(hiveFileBelongsToServer('LIBFAV_s_1111.hive', 111), isFalse);
      expect(hiveFileBelongsToServer('s_1111_playlist_songs_abc.hive', 11), isFalse);
    });

    test('does not match legacy unsuffixed boxes', () {
      expect(hiveFileBelongsToServer('LIBFAV.hive', 111), isFalse);
      expect(hiveFileBelongsToServer('AppPrefs.hive', 111), isFalse);
    });

    test('does not match non-hive files', () {
      expect(hiveFileBelongsToServer('LIBFAV_s_111.lock', 111), isFalse);
      expect(hiveFileBelongsToServer('thumbnails_s_111.hive.bak', 111), isFalse);
    });
  });
}
