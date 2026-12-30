import 'package:doudou/l10n/app_localizations.dart';
import 'package:doudou/models/server.dart';
import 'package:doudou/services/backend/doudou_server_backend.dart';
import 'package:doudou/services/backend/music_backend.dart';
import 'package:doudou/services/doudou_api/models.dart';
import 'package:doudou/services/doudou_api/token_store.dart';
import 'package:doudou/ui/screens/Settings/doudou_server_management.dart';
import 'package:doudou/ui/screens/Settings/settings_screen_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'dart:io';

class _ManagementBackend extends DoudouServerBackend {
  _ManagementBackend(SettingsServer server, this.meta)
      : super(server, tokenStore: MemoryDoudouTokenStore());

  final ServerMeta meta;
  var updateCalls = 0;
  var rollbackCalls = 0;
  var sessionLoads = 0;
  final revoked = <String>[];
  List<ApiSession> sessionList = [];

  @override
  Future<ServerMeta> serverMeta() async => meta;

  @override
  Future<void> runServerUpdate() async {
    updateCalls++;
  }

  @override
  Future<void> runServerRollback() async {
    rollbackCalls++;
  }

  @override
  Future<List<ApiSession>> sessions() async {
    sessionLoads++;
    return sessionList;
  }

  @override
  Future<void> revokeSession(String id) async {
    revoked.add(id);
    sessionList = sessionList.where((session) => session.id != id).toList();
  }
}

class _ManagementSettings extends SettingsScreenController {
  _ManagementSettings(this.backend);

  final MusicBackend backend;

  @override
  // ignore: must_call_super
  void onInit() {}

  @override
  MusicBackend backendForServer(SettingsServer server) => backend;
}

Widget _wrap(Widget child) => MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: child),
    );

ApiSession _session({
  String id = 'session-1',
  bool current = false,
  String? deviceName,
}) =>
    ApiSession(
      id: id,
      userId: 'user-1',
      deviceName: deviceName,
      createdAt: DateTime.utc(2026),
      expiresAt: DateTime.utc(2030),
      lastIp: '192.168.1.20',
      current: current,
    );

SettingsServer _server() => SettingsServer(
      id: 7,
      name: 'Doudou',
      type: ServerType.doudou,
      serverUrl: 'https://server.example',
    );

ServerMeta _meta(
        {bool updateCapable = false, bool rollbackAvailable = false}) =>
    ServerMeta(
      serverVersion: '24.1.0',
      apiVersion: '1.0.0',
      minimumClientVersion: '0.0.0',
      capabilities: const [],
      setupRequired: false,
      securityWarnings: const [],
      updateCapable: updateCapable,
      rollbackAvailable: rollbackAvailable,
      updateAvailable: false,
    );

void main() {
  late Directory hiveDir;

  setUp(() async {
    hiveDir = await Directory.systemTemp.createTemp('doudou_management_test_');
    Hive.init(hiveDir.path);
    await Hive.openBox('AppPrefs');
  });

  tearDown(() async {
    await Hive.close();
    await hiveDir.delete(recursive: true);
  });

  test('session labels prefer the device name', () {
    expect(sessionDisplayLabel(_session(deviceName: 'Linux desktop')),
        'Linux desktop');
  });

  test('session labels mark the current session and fall back to ip', () {
    expect(sessionDisplayLabel(_session(current: true, deviceName: 'Phone')),
        'Phone (current)');
    expect(sessionDisplayLabel(_session()), '192.168.1.20');
  });

  testWidgets('management actions are gated by advertised server capabilities',
      (tester) async {
    final server = _server();
    final backend = _ManagementBackend(server, _meta(updateCapable: true));
    final settings = _ManagementSettings(backend);
    settings.servers.add(server);
    settings.activeServerId.value = server.id;
    Get.put<SettingsScreenController>(settings);
    addTearDown(() => Get.delete<SettingsScreenController>(force: true));

    await tester.pumpWidget(_wrap(const DoudouServerManagementTile()));
    await tester.pumpAndSettle();

    expect(find.text('Update server'), findsOneWidget);
    expect(find.text('Roll back server'), findsNothing);

    await tester.tap(find.text('Update server'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Confirm'));
    await tester.pumpAndSettle();

    expect(backend.updateCalls, 1);
    expect(backend.rollbackCalls, 0);
  });

  testWidgets('rollback action runs when rollback is available',
      (tester) async {
    final server = _server();
    final backend = _ManagementBackend(server, _meta(rollbackAvailable: true));
    final settings = _ManagementSettings(backend);
    settings.servers.add(server);
    settings.activeServerId.value = server.id;
    Get.put<SettingsScreenController>(settings);
    addTearDown(() => Get.delete<SettingsScreenController>(force: true));

    await tester.pumpWidget(_wrap(const DoudouServerManagementTile()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Roll back server'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Confirm'));
    await tester.pumpAndSettle();

    expect(backend.rollbackCalls, 1);
    expect(backend.updateCalls, 0);
  });

  testWidgets('sessions dialog revokes only non-current sessions',
      (tester) async {
    final backend = _ManagementBackend(_server(), _meta());
    backend.sessionList = [
      _session(id: 'current-session', current: true, deviceName: 'This device'),
      _session(id: 'old-session', deviceName: 'Old laptop'),
    ];

    await tester.pumpWidget(_wrap(DoudouSessionsDialog(backend: backend)));
    await tester.pumpAndSettle();

    expect(find.text('This device (current)'), findsOneWidget);
    expect(find.byIcon(Icons.delete_outline), findsOneWidget);

    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pump();
    await tester.pumpAndSettle();

    expect(backend.revoked, ['old-session']);
    expect(backend.sessionLoads, 2);
    expect(find.text('Old laptop'), findsNothing);
  });
}
