import 'dart:io';

import 'package:doudou/l10n/app_localizations.dart';
import 'package:doudou/models/server.dart';
import 'package:doudou/services/backend/doudou_server_backend.dart';
import 'package:doudou/services/backend/music_backend.dart';
import 'package:doudou/services/doudou_api/models.dart';
import 'package:doudou/services/doudou_api/token_store.dart';
import 'package:doudou/services/library_sync_service.dart';
import 'package:doudou/ui/screens/Settings/settings_screen.dart';
import 'package:doudou/ui/screens/Settings/settings_screen_controller.dart';
import 'package:doudou/ui/utils/theme_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hive/hive.dart';

import '../../fakes.dart';

class _AdminBackend extends DoudouServerBackend {
  _AdminBackend()
      : super(
          SettingsServer(
              id: 5,
              name: 'Doudou',
              type: ServerType.doudou,
              serverUrl: 'http://x'),
          tokenStore: MemoryDoudouTokenStore(),
        );

  @override
  Future<ApiUser> currentUser() async =>
      ApiUser(id: 'a1', username: 'admin', role: 'admin');
}

class _SectionSettings extends FakeSettingsScreenController {
  _SectionSettings(this.backend);

  final MusicBackend backend;

  @override
  MusicBackend backendForServer(SettingsServer server) => backend;
}

Widget _wrap(Widget child) {
  return MaterialApp(
    locale: const Locale('en'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: child),
  );
}

void main() {
  late Directory dir;

  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('settings_server_section_');
    Hive.init(dir.path);
    await Hive.openBox('AppPrefs');
    Get.put<LibrarySyncService>(FakeLibrarySyncService());
    Get.put(ThemeController());
  });

  tearDown(() async {
    Get.reset();
    await Hive.close();
    await dir.delete(recursive: true);
  });

  Future<void> pumpDesktopSettings(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_wrap(const SettingsScreen()));
    await tester.pumpAndSettle();
  }

  Future<void> pumpSettings(WidgetTester tester) async {
    tester.view.physicalSize = const Size(600, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_wrap(const SettingsScreen()));
    await tester.pumpAndSettle();
  }

  testWidgets('server section is greyed out for non-doudou servers',
      (tester) async {
    Get.put<SettingsScreenController>(
        _SectionSettings(_AdminBackend())..serverType = ServerType.jellyfin);
    await pumpSettings(tester);

    expect(find.text('Server'), findsOneWidget);
    final row = tester.widget<ListTile>(find.ancestor(
        of: find.text('Server'), matching: find.byType(ListTile)));
    expect(row.enabled, isFalse);

    await tester.tap(find.text('Server'));
    await tester.pumpAndSettle();

    expect(find.text('Manage accounts'), findsNothing);
    expect(find.text('Import backup (.hmb)'), findsNothing);
  });

  testWidgets('server section opens for doudou servers', (tester) async {
    Get.put<SettingsScreenController>(
        _SectionSettings(_AdminBackend())..serverType = ServerType.doudou);
    await pumpSettings(tester);

    final row = tester.widget<ListTile>(find.ancestor(
        of: find.text('Server'), matching: find.byType(ListTile)));
    expect(row.enabled, isTrue);

    await tester.tap(find.text('Server'));
    await tester.pumpAndSettle();

    expect(find.text('Manage accounts'), findsOneWidget);
    expect(find.text('Import backup (.hmb)'), findsOneWidget);
  });

  testWidgets('desktop nav ignores taps on the greyed server section',
      (tester) async {
    Get.put<SettingsScreenController>(
        _SectionSettings(_AdminBackend())..serverType = ServerType.jellyfin);
    await pumpDesktopSettings(tester);

    await tester.tap(find.text('Server'));
    await tester.pumpAndSettle();

    expect(find.text('Manage accounts'), findsNothing);
  });

  testWidgets('desktop nav opens the server section for doudou servers',
      (tester) async {
    Get.put<SettingsScreenController>(
        _SectionSettings(_AdminBackend())..serverType = ServerType.doudou);
    await pumpDesktopSettings(tester);

    await tester.tap(find.text('Server'));
    await tester.pumpAndSettle();

    expect(find.text('Manage accounts'), findsOneWidget);
    expect(find.text('Import backup (.hmb)'), findsOneWidget);
  });
}
