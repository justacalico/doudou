import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:doudou/l10n/app_localizations.dart';
import 'package:doudou/services/server_connectivity_service.dart';
import 'package:doudou/ui/widgets/songinfo_bottom_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hive/hive.dart';

import '../../goldens/golden_fakes.dart';

void main() {
  late Directory hiveDir;

  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    hiveDir = await Directory.systemTemp.createTemp('songinfo_connectivity_');
    Hive.init(hiveDir.path);
    await Hive.openBox('AppPrefs');
    await Hive.openBox('SongDownloads');
    await Hive.openBox('SongsCache');
    await Hive.openBox('SongsUrlCache');
    await Hive.openBox('LibraryPlaylists');
    await Hive.openBox('LIBFAV');
    await Hive.openBox('LIBRP');
    Directory('/tmp/doudou_golden_support/Music').createSync(recursive: true);
  });

  tearDownAll(() async {
    await Hive.close();
    await hiveDir.delete(recursive: true);
  });

  setUp(() async {
    await installGoldenDeps();
  });

  tearDown(() {
    Get.reset();
  });

  const song = MediaItem(
    id: 'song-1',
    title: 'Test song',
    artist: 'Test Artist',
    album: 'Test Album',
    duration: Duration(minutes: 3),
    extras: {
      'url': 'https://example.com/song.mp3',
      'album': {'name': 'Test Album', 'id': 'album-1'},
      'artists': [
        {'name': 'Test Artist', 'id': 'artist-1'},
      ],
    },
  );

  Future<void> pumpSheet(WidgetTester tester) async {
    await tester.pumpWidget(
      const GetMaterialApp(
        locale: Locale('en', 'AU'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: SongInfoBottomSheet(song),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  ListTile tileWithText(WidgetTester tester, String text) {
    return tester.widget<ListTile>(
      find.ancestor(of: find.text(text), matching: find.byType(ListTile)),
    );
  }

  testWidgets('go to album and artist are disabled when server is unreachable',
      (tester) async {
    final connectivity = ServerConnectivityService(
      probeBackend: (_) async => false,
    );
    Get.put(connectivity);
    await pumpSheet(tester);
    expect(connectivity.serverReachable.value, isFalse);

    final albumTile = tileWithText(tester, 'Go to album');
    expect(albumTile.enabled, isFalse);
    expect(albumTile.onTap, isNull);

    final artistTile = tileWithText(tester, 'View Artist (Test Artist)');
    expect(artistTile.enabled, isFalse);
    expect(artistTile.onTap, isNull);

    Get.delete<ServerConnectivityService>(force: true);
    await tester.pump();
  });

  testWidgets('go to album and artist are enabled when server is reachable',
      (tester) async {
    final connectivity = ServerConnectivityService(
      probeBackend: (_) async => true,
    );
    Get.put(connectivity);
    await pumpSheet(tester);
    expect(connectivity.serverReachable.value, isTrue);

    expect(tileWithText(tester, 'Go to album').enabled, isTrue);
    expect(tileWithText(tester, 'Go to album').onTap, isNotNull);
    expect(tileWithText(tester, 'View Artist (Test Artist)').enabled, isTrue);
    expect(
        tileWithText(tester, 'View Artist (Test Artist)').onTap, isNotNull);

    Get.delete<ServerConnectivityService>(force: true);
    await tester.pump();
  });
}
