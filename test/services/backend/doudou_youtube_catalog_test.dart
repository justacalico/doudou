import 'package:doudou/services/backend/doudou_youtube_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('annotates nested YouTube tracks with their backend identity', () {
    final result = {
      'tracks': [
        {
          'videoId': 'abc123',
          'related': [
            {'videoId': 'def456'}
          ],
        }
      ],
    };

    annotateYouTubeCatalog(result, 'backend-1');

    final track = (result['tracks'] as List).first as Map;
    expect(track['backendType'], 'youtubeMusic');
    expect(track['doudouBackendId'], 'backend-1');
    expect((track['related'] as List).first['backendType'], 'youtubeMusic');
  });

  test('recognizes only canonical UUIDs', () {
    expect(looksLikeUuid('1e045290-bdd4-4986-a62b-b09cd7b30106'), isTrue);
    expect(looksLikeUuid('youtube-playlist'), isFalse);
    expect(looksLikeUuid(''), isFalse);
  });

  test('collects unique song maps from nested catalog responses', () {
    final response = {
      'contents': [
        {
          'videoId': 'song-1',
          'title': 'One',
          'related': [
            {'videoId': 'song-2', 'title': 'Two'},
            {'videoId': 'song-1', 'title': 'Duplicate'},
          ],
        },
        {'playlistId': 'not-a-song', 'title': 'Playlist'},
      ],
    };

    final songs = youtubeCatalogSongMaps(response);

    expect(songs.map((song) => song['videoId']), ['song-1', 'song-2']);
  });
}
