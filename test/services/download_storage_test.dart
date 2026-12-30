import 'dart:io';

import 'package:doudou/services/download_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('detects local download paths from direct and stream fields', () {
    expect(downloadedSongPath({'url': '/music/a.m4a'}), '/music/a.m4a');
    expect(
      downloadedSongPath({
        'url': 'https://server/stream',
        'streamInfo': [
          true,
          {'url': '/music/b.opus'}
        ],
      }),
      '/music/b.opus',
    );
    expect(downloadedSongPath({'url': 'https://server/stream'}), isNull);
  });

  test('reports present and missing download storage', () {
    final report = inspectDownloadStorage(
      [
        {'url': '/music/a.m4a'},
        {'url': '/music/missing.m4a'},
        {'url': 'https://server/stream'},
      ],
      fileExists: (path) => path == '/music/a.m4a',
      fileSize: (_) => 2048,
    );

    expect(report.totalRecords, 3);
    expect(report.presentRecords, 1);
    expect(report.missingRecords, 2);
    expect(report.presentBytes, 2048);
  });

  test('finds stale download keys without deleting valid records', () {
    final missing = missingDownloadKeys(
      {
        'valid': {'url': '/music/a.m4a'},
        'stale': {'url': '/music/b.m4a'},
        'remote': {'url': 'https://server/stream'},
      },
      fileExists: (path) => path == '/music/a.m4a',
    );

    expect(missing, containsAll(['stale', 'remote']));
    expect(missing, isNot(contains('valid')));
  });

  test('formats byte counts for display', () {
    expect(formatStorageBytes(512), '512 B');
    expect(formatStorageBytes(2048), '2.0 KB');
    expect(formatStorageBytes(3 * 1024 * 1024), '3.0 MB');
  });
}
