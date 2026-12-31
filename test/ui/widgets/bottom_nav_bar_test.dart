import 'dart:io';

import 'package:doudou/l10n/app_localizations.dart';
import 'package:doudou/services/server_connectivity_service.dart';
import 'package:doudou/ui/screens/Home/home_screen_controller.dart';
import 'package:doudou/ui/widgets/bottom_nav_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hive/hive.dart';

import '../../goldens/golden_fakes.dart';

class _SpyHomeScreenController extends FakeHomeScreenController {
  final bottomNavSelections = <int>[];

  @override
  void onBottonBarTabSelected(int index) {
    bottomNavSelections.add(index);
  }

  @override
  void onSideBarTabSelected(int index) {}
}

void main() {
  late Directory hiveDir;

  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    hiveDir = await Directory.systemTemp.createTemp('bottom_nav_bar_test_');
    Hive.init(hiveDir.path);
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

  Future<void> pumpNavBar(WidgetTester tester) {
    return tester.pumpWidget(
      const GetMaterialApp(
        locale: Locale('en', 'AU'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: BottomNavBar(),
          ),
        ),
      ),
    );
  }

  testWidgets('home and search do not navigate when server is unreachable',
      (tester) async {
    final spy = _SpyHomeScreenController();
    Get.replace<HomeScreenController>(spy);
    final connectivity = ServerConnectivityService(
      probeBackend: (_) async => false,
    );
    Get.put(connectivity);
    await pumpNavBar(tester);
    await tester.pumpAndSettle();
    expect(connectivity.serverReachable.value, isFalse);
    spy.bottomNavSelections.clear();

    await tester.tap(find.text('Home'));
    await tester.pump();
    await tester.tap(find.text('Search'));
    await tester.pump();
    expect(spy.bottomNavSelections, isEmpty);

    await tester.tap(find.text('Library'));
    await tester.pump();
    expect(spy.bottomNavSelections, [2]);

    Get.delete<ServerConnectivityService>(force: true);
    await tester.pump();
  });

  testWidgets('home and search navigate when server is reachable',
      (tester) async {
    final spy = _SpyHomeScreenController();
    Get.replace<HomeScreenController>(spy);
    spy.tabIndex.value = 2;
    final connectivity = ServerConnectivityService(
      probeBackend: (_) async => true,
    );
    Get.put(connectivity);
    await pumpNavBar(tester);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Home'));
    await tester.pump();
    expect(spy.bottomNavSelections, [0]);

    Get.delete<ServerConnectivityService>(force: true);
    await tester.pump();
  });
}
