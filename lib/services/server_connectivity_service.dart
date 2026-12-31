import 'dart:async';

import 'package:get/get.dart';

import '/services/backend/music_backend.dart';
import '/ui/screens/Home/home_screen_controller.dart';
import '/ui/screens/Settings/settings_screen_controller.dart';
import '/ui/shell_controller.dart';

class ServerConnectivityService extends GetxService {
  ServerConnectivityService({
    Future<bool> Function(MusicBackend backend)? probeBackend,
    Duration reachableInterval = const Duration(seconds: 30),
    Duration unreachableInterval = const Duration(seconds: 8),
  })  : _probeBackend = probeBackend,
        _reachableInterval = reachableInterval,
        _unreachableInterval = unreachableInterval;

  final Future<bool> Function(MusicBackend backend)? _probeBackend;
  final Duration _reachableInterval;
  final Duration _unreachableInterval;

  final serverReachable = true.obs;

  Timer? _timer;
  bool _probing = false;
  Worker? _serverWorker;
  Worker? _redirectWorker;

  static const sidebarGreyedTabs = {0, 1, 3, 4, 5, 6};
  static const bottomNavGreyedTabs = {0, 1};

  static bool isGreyedTab(int index, {required bool useBottomNav}) =>
      (useBottomNav ? bottomNavGreyedTabs : sidebarGreyedTabs).contains(index);

  @override
  void onInit() {
    super.onInit();
    _serverWorker = ever(
      Get.find<SettingsScreenController>().activeServerId,
      (_) => probeNow(),
    );
    _redirectWorker = ever(serverReachable, (bool reachable) {
      if (!reachable) _redirectToLibrary();
    });
    probeNow();
  }

  @override
  void onClose() {
    _timer?.cancel();
    _serverWorker?.dispose();
    _redirectWorker?.dispose();
    super.onClose();
  }

  Future<void> probeNow() async {
    if (_probing) return;
    _probing = true;
    try {
      final settings = Get.find<SettingsScreenController>();
      final server = settings.activeServer;
      if (server == null) {
        serverReachable.value = true;
        return;
      }
      final serverId = server.id;
      var result = false;
      try {
        final backend = settings.backendForServer(server);
        result = await (_probeBackend?.call(backend) ?? backend.ping());
      } catch (_) {
        result = false;
      }
      if (settings.activeServer?.id == serverId) {
        serverReachable.value = result;
      }
    } finally {
      _probing = false;
      _scheduleNext();
    }
  }

  void _scheduleNext() {
    _timer?.cancel();
    final interval =
        serverReachable.value ? _reachableInterval : _unreachableInterval;
    _timer = Timer(interval, probeNow);
  }

  void _redirectToLibrary() {
    if (!Get.isRegistered<HomeScreenController>() ||
        !Get.isRegistered<ShellController>()) {
      return;
    }
    final home = Get.find<HomeScreenController>();
    final useBottomNav = Get.find<ShellController>().useBottomNav.value;
    if (isGreyedTab(home.tabIndex.value, useBottomNav: useBottomNav)) {
      home.onSideBarTabSelected(2);
    }
  }
}
