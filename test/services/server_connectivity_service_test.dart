import 'dart:io';

import 'package:doudou/models/server.dart';
import 'package:doudou/services/backend/music_backend.dart';
import 'package:doudou/services/backend/noop_backend.dart';
import 'package:doudou/services/server_connectivity_service.dart';
import 'package:doudou/ui/screens/Home/home_screen_controller.dart';
import 'package:doudou/ui/shell_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:google_fonts/google_fonts.dart';

import '../goldens/golden_fakes.dart';

class _ConnectivitySettings extends GoldenSettingsScreenController {
  @override
  MusicBackend backendForServer(SettingsServer server) => NoOpBackend();
}

class _SpyHomeScreenController extends FakeHomeScreenController {
  int? selectedTab;

  @override
  void onSideBarTabSelected(int index) {
    selectedTab = index;
    tabIndex.value = index;
  }
}

Future<void> flush() async {
  for (var i = 0; i < 6; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late Directory dir;

  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('connectivity_test_');
    Hive.init(dir.path);
    await Hive.openBox('AppPrefs');
  });

  tearDown(() async {
    Get.reset();
    await Hive.close();
    await dir.delete(recursive: true);
  });

  group('tab classification', () {
    test('sidebar mode greys everything but library and settings', () {
      for (final greyed in [0, 1, 3, 4, 5, 6]) {
        expect(
            ServerConnectivityService.isGreyedTab(greyed, useBottomNav: false),
            isTrue,
            reason: 'tab $greyed should be greyed');
      }
      for (final kept in [2, 7]) {
        expect(
            ServerConnectivityService.isGreyedTab(kept, useBottomNav: false),
            isFalse,
            reason: 'tab $kept should stay enabled');
      }
    });

    test('bottom nav mode greys only home and search', () {
      expect(ServerConnectivityService.isGreyedTab(0, useBottomNav: true),
          isTrue);
      expect(ServerConnectivityService.isGreyedTab(1, useBottomNav: true),
          isTrue);
      expect(ServerConnectivityService.isGreyedTab(2, useBottomNav: true),
          isFalse);
      expect(ServerConnectivityService.isGreyedTab(3, useBottomNav: true),
          isFalse);
    });
  });

  group('probing', () {
    late _ConnectivitySettings settings;

    setUp(() async {
      settings = _ConnectivitySettings();
      await installGoldenDeps(settings: settings);
    });

    ServerConnectivityService startService(bool Function() probeResult,
        {void Function()? onProbe}) {
      final service = ServerConnectivityService(
        probeBackend: (backend) async {
          onProbe?.call();
          return probeResult();
        },
      );
      Get.put(service);
      return service;
    }

    test('marks the server unreachable when the probe fails', () async {
      final service = startService(() => false);
      await flush();
      expect(service.serverReachable.value, isFalse);
    });

    test('marks the server reachable when the probe succeeds', () async {
      final service = startService(() => true);
      await flush();
      expect(service.serverReachable.value, isTrue);
    });

    test('recovers when a later probe succeeds', () async {
      var result = false;
      final service = startService(() => result);
      await flush();
      expect(service.serverReachable.value, isFalse);
      result = true;
      await service.probeNow();
      await flush();
      expect(service.serverReachable.value, isTrue);
    });

    test('reprobes when the active server changes', () async {
      var calls = 0;
      startService(() => true, onProbe: () => calls++);
      await flush();
      final initial = calls;
      expect(initial, greaterThan(0));
      settings.activeServerId.value = 42;
      await flush();
      expect(calls, greaterThan(initial));
    });

    test('redirects from a greyed tab to the library when lost', () async {
      final home = _SpyHomeScreenController();
      Get.put<HomeScreenController>(home);
      home.tabIndex.value = 0;
      startService(() => false);
      await flush();
      expect(home.selectedTab, 2);
    });

    test('redirects away from search and library shortcuts', () async {
      final home = _SpyHomeScreenController();
      Get.put<HomeScreenController>(home);
      final service = startService(() => false);
      await flush();
      expect(service.serverReachable.value, isFalse);
      for (final tab in [1, 3, 4, 5, 6]) {
        service.serverReachable.value = true;
        await flush();
        home.selectedTab = null;
        home.tabIndex.value = tab;
        service.serverReachable.value = false;
        await flush();
        expect(home.selectedTab, 2, reason: 'tab $tab should redirect');
      }
    });

    test('stays on the library and settings tabs', () async {
      final home = _SpyHomeScreenController();
      Get.put<HomeScreenController>(home);
      final service = startService(() => false);
      await flush();
      for (final tab in [2, 7]) {
        service.serverReachable.value = true;
        await flush();
        home.selectedTab = null;
        home.tabIndex.value = tab;
        service.serverReachable.value = false;
        await flush();
        expect(home.selectedTab, isNull, reason: 'tab $tab should not move');
      }
    });

    test('does not redirect when the server is reachable', () async {
      final home = _SpyHomeScreenController();
      Get.put<HomeScreenController>(home);
      home.tabIndex.value = 0;
      startService(() => true);
      await flush();
      expect(home.selectedTab, isNull);
    });
  });
}
