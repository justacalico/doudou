import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:doudou/models/server.dart';
import 'package:doudou/services/backend/doudou_server_backend.dart';
import 'package:doudou/services/backend/noop_backend.dart';
import 'package:doudou/services/doudou_api/models.dart';
import 'package:doudou/services/doudou_api/token_store.dart';
import 'package:doudou/services/downloader.dart';
import 'package:doudou/ui/screens/Settings/settings_screen_controller.dart';
import 'package:doudou/utils/box_names.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';

import '../fakes.dart';

class RecordingBackend extends NoOpBackend {
  final downloadReports = <Map<String, dynamic>>[];

  @override
  Future<void> reportDownload(
    Map<String, dynamic> track, {
    required String state,
    int? fileSize,
  }) async {
    downloadReports.add({
      'track': track,
      'state': state,
      'fileSize': fileSize,
    });
  }
}

class ReconcileBackend extends DoudouServerBackend {
  ReconcileBackend()
      : super(
          SettingsServer(
            id: 0,
            name: 'Doudou',
            type: ServerType.doudou,
            serverUrl: 'https://server.example',
          ),
          tokenStore: MemoryDoudouTokenStore(),
        );

  final downloadReports = <Map<String, dynamic>>[];
  List<ApiDownloadRecord> records = [];

  @override
  Future<String> currentDeviceId() async => 'test-device';

  @override
  Future<List<ApiDownloadRecord>> downloadRecords({String? deviceId}) async =>
      records;

  @override
  Future<void> reportDownload(
    Map<String, dynamic> track, {
    required String state,
    int? fileSize,
  }) async {
    downloadReports.add({
      'track': track,
      'state': state,
      'fileSize': fileSize,
    });
  }
}

ApiDownloadRecord downloadRecord(String itemId, String state) =>
    ApiDownloadRecord(
      deviceId: 'test-device',
      media: ApiMediaItem(
        id: 'media-$itemId',
        backendId: 'backend-1',
        backendItemId: itemId,
        kind: 'song',
        title: itemId,
        artists: const [],
        streamUrl: '',
        metadata: const {},
      ),
      state: state,
      updatedAt: DateTime.utc(2026),
    );

void main() {
  late Directory dir;
  late Box downloadsBox;
  late Downloader downloader;

  MediaItem song(String id) => MediaItem(id: id, title: 'song $id');

  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('doudou_downloader_test_');
    Hive.init(dir.path);
    await Hive.openBox('AppPrefs');
    Get.testMode = true;
  });

  tearDownAll(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  setUp(() async {
    Get.put<SettingsScreenController>(FakeSettingsScreenController());
    downloadsBox = await Hive.openBox(songDownloadsBoxName(0));
    downloader = Downloader();
    downloader.debugWriteFileStream = (_) async => true;
  });

  tearDown(() async {
    await downloadsBox.clear();
    await downloadsBox.close();
    downloader.debugWriteFileStream = null;
    await Get.delete<SettingsScreenController>(force: true);
  });

  group('downloadSongList', () {
    test('returns zero failures when every song writes', () async {
      final failures =
          await downloader.downloadSongList([song('a'), song('b')]);

      expect(failures, 0);
    });

    test('counts failed writes and still processes later songs', () async {
      final attempted = <String>[];
      downloader.debugWriteFileStream = (s) async {
        attempted.add(s.id);
        return s.id != 'bad';
      };

      final failures = await downloader
          .downloadSongList([song('ok'), song('bad'), song('ok2')]);

      expect(failures, 1);
      expect(attempted, ['ok', 'bad', 'ok2']);
    });

    test('skips songs already recorded as downloaded', () async {
      await downloadsBox.put('done', {'videoId': 'done'});
      var calls = 0;
      downloader.debugWriteFileStream = (_) async {
        calls++;
        return true;
      };

      final failures =
          await downloader.downloadSongList([song('done'), song('new')]);

      expect(failures, 0);
      expect(calls, 1);
    });
  });

  group('server integration', () {
    test('doudou uses direct backend stream downloads', () {
      expect(backendUsesDirectStreamDownload('doudou'), isTrue);
      expect(backendUsesDirectStreamDownload('subsonic'), isTrue);
      expect(backendUsesDirectStreamDownload('youtubeMusic'), isFalse);
      expect(backendUsesDirectStreamDownload(null), isFalse);
    });

    test('reports completed downloads for doudou servers', () async {
      final settings =
          Get.find<SettingsScreenController>() as FakeSettingsScreenController;
      settings.serverType = ServerType.doudou;
      final backend = RecordingBackend();
      settings.backend = backend;
      const media = MediaItem(
        id: 'media-1',
        title: 'song media-1',
        extras: {},
      );

      await downloader.reportServerDownload(media, fileSize: 12345);

      expect(backend.downloadReports, hasLength(1));
      final report = backend.downloadReports.single;
      expect(report['state'], 'complete');
      expect(report['fileSize'], 12345);
      expect(report['track']['videoId'], 'media-1');
    });

    test('reconciles local download files with server records', () async {
      final settings =
          Get.find<SettingsScreenController>() as FakeSettingsScreenController;
      settings.serverType = ServerType.doudou;
      final backend = ReconcileBackend();
      settings.backend = backend;
      final presentFile = await File('${dir.path}/present.m4a').create();
      await presentFile.writeAsBytes(List.filled(128, 1));
      final missingPath = '${dir.path}/missing.m4a';
      await downloadsBox.put('present', {
        'videoId': 'present',
        'title': 'Present',
        'url': presentFile.path,
      });
      await downloadsBox.put('missing', {
        'videoId': 'missing',
        'title': 'Missing',
        'url': missingPath,
      });
      backend.records = [
        downloadRecord('present', 'missing'),
        downloadRecord('missing', 'complete'),
      ];

      final report = await downloader.reconcileServerDownloads();

      expect(report.presentRecords, 1);
      expect(report.missingRecords, 1);
      final byId = {
        for (final report in backend.downloadReports)
          report['track']['videoId'] as String: report,
      };
      expect(byId['present']?['state'], 'complete');
      expect(byId['present']?['fileSize'], 128);
      expect(byId['missing']?['state'], 'missing');
    });

    test('reconciliation matches download records to the right backend',
        () async {
      final settings =
          Get.find<SettingsScreenController>() as FakeSettingsScreenController;
      settings.serverType = ServerType.doudou;
      final backend = ReconcileBackend();
      settings.backend = backend;
      final presentFile = await File('${dir.path}/backend-scoped.m4a').create();
      await downloadsBox.put('same-song', {
        'videoId': 'same-song',
        'title': 'Backend scoped',
        'url': presentFile.path,
        'doudouBackendId': 'backend-2',
      });
      backend.records = [
        downloadRecord('same-song', 'missing'),
        ApiDownloadRecord(
          deviceId: 'test-device',
          media: ApiMediaItem(
            id: 'media-backend-2',
            backendId: 'backend-2',
            backendItemId: 'same-song',
            kind: 'song',
            title: 'same-song',
            artists: const [],
            streamUrl: '',
            metadata: const {},
          ),
          state: 'complete',
          updatedAt: DateTime.utc(2026),
        ),
      ];

      await downloader.reconcileServerDownloads();

      expect(backend.downloadReports, isEmpty);
    });

    test('cleanup removes records whose files no longer exist', () async {
      final presentFile =
          await File('${dir.path}/cleanup-present.m4a').create();
      await downloadsBox.put('present', {
        'videoId': 'present',
        'url': presentFile.path,
      });
      await downloadsBox.put('missing', {
        'videoId': 'missing',
        'url': '${dir.path}/cleanup-missing.m4a',
      });

      final removed = await downloader.cleanMissingDownloadRecords();

      expect(removed, 1);
      expect(downloadsBox.containsKey('present'), isTrue);
      expect(downloadsBox.containsKey('missing'), isFalse);
    });
    test('does not report downloads for non-doudou servers', () async {
      final settings =
          Get.find<SettingsScreenController>() as FakeSettingsScreenController;
      settings.serverType = ServerType.youtubeMusic;
      final backend = RecordingBackend();
      settings.backend = backend;

      await downloader.reportServerDownload(song('media-1'), fileSize: 12345);

      expect(backend.downloadReports, isEmpty);
    });
  });

  group('triggerDownloadingJob', () {
    test('drains the song queue without recursion', () async {
      downloader.songQueue.addAll([song('a'), song('b')]);

      await downloader.triggerDownloadingJob();

      expect(downloader.songQueue, isEmpty);
      expect(downloader.isJobRunning.value, isFalse);
    });

    test('keeps working when songs are queued mid-job', () async {
      // Second song is enqueued while the job is already running; the loop
      // must pick it up instead of relying on a recursive re-entry.
      var writes = 0;
      downloader.debugWriteFileStream = (s) async {
        writes++;
        if (writes == 1) downloader.songQueue.add(song('late'));
        return true;
      };
      downloader.songQueue.add(song('first'));

      await downloader.triggerDownloadingJob();

      expect(writes, 2);
      expect(downloader.songQueue, isEmpty);
    });
  });
}
