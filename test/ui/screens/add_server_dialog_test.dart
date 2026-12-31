import 'dart:io';

import 'package:doudou/l10n/app_localizations.dart';
import 'package:doudou/models/server.dart';
import 'package:doudou/services/doudou_api/doudou_api_client.dart';
import 'package:doudou/ui/screens/Settings/add_server_dialog.dart';
import 'package:doudou/ui/screens/Settings/settings_screen_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hive/hive.dart';

class _AddServerSettings extends SettingsScreenController {
  @override
  // ignore: must_call_super
  void onInit() {}

  // Skips the Hive write, which can never complete inside the fake-async zone.
  @override
  void addServerWithCredentials(
    ServerType type, {
    String? serverUrl,
    String? username,
    String? password,
  }) {
    servers.add(SettingsServer(
      id: DateTime.now().millisecondsSinceEpoch,
      name: serverUrl ?? type.name,
      type: type,
      isDefault: false,
      serverUrl: serverUrl,
      username: username,
      password: password,
    ));
  }
}

Widget _wrap(Widget child) {
  return MaterialApp(
    locale: const Locale('en'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: Center(child: child)),
  );
}

void main() {
  late Directory dir;

  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('add_server_dialog_test_');
    Hive.init(dir.path);
    await Hive.openBox('AppPrefs');
    Get.put<SettingsScreenController>(_AddServerSettings());
  });

  tearDown(() async {
    Get.reset();
    await Hive.close();
    await dir.delete(recursive: true);
  });

  Future<void> flush(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    while (tester.takeException() != null) {}
  }

  Future<void> fillAndSubmit(
    WidgetTester tester, {
    String url = 'doudou.example',
    String username = 'alice',
    String password = 'correct horse',
  }) async {
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), url);
    await tester.enterText(fields.at(1), username);
    await tester.enterText(fields.at(2), password);
    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    await flush(tester);
  }

  SettingsScreenController controller() =>
      Get.find<SettingsScreenController>();

  void useWideSurface(WidgetTester tester) {
    tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  testWidgets('saves the server when the credentials verify', (tester) async {
    useWideSurface(tester);
    var verified = false;
    String? verifiedUrl;
    await tester.pumpWidget(_wrap(AddServerDialog(
      serverType: ServerType.doudou,
      credentialVerifier: (
          {required baseUrl, required username, required password}) async {
        verified = true;
        verifiedUrl = baseUrl;
        return baseUrl;
      },
    )));
    await flush(tester);

    await fillAndSubmit(tester);

    expect(verified, isTrue);
    expect(verifiedUrl, 'http://doudou.example');
    expect(controller().servers.where((s) => s.type == ServerType.doudou),
        hasLength(1));
  });

  testWidgets('defaults doudou servers to plain http', (tester) async {
    useWideSurface(tester);
    String? verifiedUrl;
    await tester.pumpWidget(_wrap(AddServerDialog(
      serverType: ServerType.doudou,
      credentialVerifier: (
          {required baseUrl, required username, required password}) async {
        verifiedUrl = baseUrl;
        return baseUrl;
      },
    )));
    await flush(tester);

    await fillAndSubmit(tester, url: '127.0.0.1:8461');

    expect(verifiedUrl, 'http://127.0.0.1:8461');
  });

  testWidgets('saves the corrected url returned by verification',
      (tester) async {
    useWideSurface(tester);
    await tester.pumpWidget(_wrap(AddServerDialog(
      serverType: ServerType.doudou,
      credentialVerifier: (
          {required baseUrl, required username, required password}) async {
        return baseUrl.replaceFirst('https://', 'http://');
      },
    )));
    await flush(tester);

    await fillAndSubmit(tester);

    final saved =
        controller().servers.where((s) => s.type == ServerType.doudou);
    expect(saved, hasLength(1));
    expect(saved.first.serverUrl, 'http://doudou.example');
  });

  testWidgets('keeps https as the default for other server types',
      (tester) async {
    useWideSurface(tester);
    await tester.pumpWidget(_wrap(const AddServerDialog(
      serverType: ServerType.subsonic,
    )));
    await flush(tester);

    await fillAndSubmit(tester);

    final saved =
        controller().servers.where((s) => s.type == ServerType.subsonic);
    expect(saved, hasLength(1));
    expect(saved.first.serverUrl, 'https://doudou.example');
  });

  testWidgets('rejects invalid credentials and keeps the server unsaved',
      (tester) async {
    useWideSurface(tester);
    await tester.pumpWidget(_wrap(AddServerDialog(
      serverType: ServerType.doudou,
      credentialVerifier: (
          {required baseUrl, required username, required password}) async {
        throw DoudouApiException(
          message: 'Authentication is required',
          statusCode: 401,
        );
      },
    )));
    await flush(tester);

    await fillAndSubmit(tester, password: 'wrong');

    expect(controller().servers.where((s) => s.type == ServerType.doudou),
        isEmpty);
    expect(find.text('Incorrect username or password'), findsOneWidget);
  });

  testWidgets('shows the server error when verification fails otherwise',
      (tester) async {
    useWideSurface(tester);
    await tester.pumpWidget(_wrap(AddServerDialog(
      serverType: ServerType.doudou,
      credentialVerifier: (
          {required baseUrl, required username, required password}) async {
        throw DoudouApiException(message: 'Server request failed');
      },
    )));
    await flush(tester);

    await fillAndSubmit(tester);

    expect(controller().servers.where((s) => s.type == ServerType.doudou),
        isEmpty);
    expect(find.text('Server request failed'), findsOneWidget);
  });

  testWidgets('does not verify when username or password is empty',
      (tester) async {
    useWideSurface(tester);
    var verifyCalls = 0;
    await tester.pumpWidget(_wrap(AddServerDialog(
      serverType: ServerType.doudou,
      credentialVerifier: (
          {required baseUrl, required username, required password}) async {
        verifyCalls++;
        return baseUrl;
      },
    )));
    await flush(tester);

    await fillAndSubmit(tester, password: '');

    expect(verifyCalls, 0);
    expect(controller().servers.where((s) => s.type == ServerType.doudou),
        isEmpty);
  });
}
