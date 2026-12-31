import 'dart:io';

import 'package:doudou/l10n/app_localizations.dart';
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
    dir = await Directory.systemTemp.createTemp('settings_app_info_license_');
    Hive.init(dir.path);
    await Hive.openBox('AppPrefs');
    Get.put<SettingsScreenController>(FakeSettingsScreenController());
    Get.put<LibrarySyncService>(FakeLibrarySyncService());
    Get.put(ThemeController());
  });

  tearDown(() async {
    Get.reset();
    await Hive.close();
    await dir.delete(recursive: true);
  });

  testWidgets('licenses row in app info opens the license page',
      (tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_wrap(const SettingsScreen()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('App Info'));
    await tester.pumpAndSettle();

    expect(find.text('Licenses'), findsOneWidget);
    await tester.tap(find.text('Licenses'));
    await tester.pumpAndSettle();

    expect(find.byType(LicensePage), findsOneWidget);
    expect(find.text('Doudou'), findsWidgets);
    expect(find.text('0.0.0'), findsOneWidget);
  });
}
