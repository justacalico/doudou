import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:doudou/l10n/app_localizations.dart';
import 'package:doudou/services/doudou_api/doudou_api_client.dart';
import 'package:doudou/services/doudou_auth_flow_service.dart';
import 'package:doudou/ui/widgets/doudou_password_change_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

class _RecordedPasswordRequest {
  _RecordedPasswordRequest(this.method, this.path, this.body, this.token);

  final String method;
  final String path;
  final Map<String, dynamic> body;
  final String? token;
}

class _PasswordAdapter implements HttpClientAdapter {
  final requests = <_RecordedPasswordRequest>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    dynamic decoded = const {};
    if (requestStream != null) {
      final chunks = await requestStream.toList();
      final bytes = chunks.expand((chunk) => chunk).toList();
      if (bytes.isNotEmpty) decoded = jsonDecode(utf8.decode(bytes));
    }
    requests.add(_RecordedPasswordRequest(
      options.method,
      Uri.parse(options.path).path,
      Map<String, dynamic>.from(decoded as Map? ?? const {}),
      options.headers['authorization']?.toString(),
    ));
    return ResponseBody.fromString('', 204);
  }

  @override
  void close({bool force = false}) {}
}

Widget _wrapOverlay() => const MaterialApp(
      locale: Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Stack(
          children: [
            Text('underlying app'),
            DoudouPasswordChangeOverlay(),
          ],
        ),
      ),
    );

void main() {
  tearDown(() {
    Get.reset();
  });

  testWidgets(
      'first login overlay validates and submits a replacement password',
      (tester) async {
    final adapter = _PasswordAdapter();
    final service = DoudouAuthFlowService(
      clientFactory: (baseUrl, token) => DoudouApiClient(
        baseUrl: baseUrl,
        token: token,
        dio: Dio()..httpClientAdapter = adapter,
      ),
    );
    Get.put<DoudouAuthFlowService>(service);

    final completion = service.requirePasswordChange(
      DoudouPasswordChangeRequest(
        serverId: 42,
        baseUrl: 'http://server.example',
        username: 'calico',
        currentPassword: 'password',
        token: 'initial-token',
      ),
    );
    await tester.pumpWidget(_wrapOverlay());
    await tester.pump();

    expect(find.text('Create a new server password'), findsOneWidget);
    expect(find.textContaining('calico'), findsOneWidget);

    var fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'short');
    await tester.enterText(fields.at(1), 'short');
    await tester
        .ensureVisible(find.widgetWithText(FilledButton, 'Change password'));
    await tester.tap(find.widgetWithText(FilledButton, 'Change password'));
    await tester.pump();
    expect(
        find.text('Passwords must be at least 10 characters'), findsOneWidget);

    fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'new server password');
    await tester.enterText(fields.at(1), 'different server password');
    await tester
        .ensureVisible(find.widgetWithText(FilledButton, 'Change password'));
    await tester.tap(find.widgetWithText(FilledButton, 'Change password'));
    await tester.pump();
    expect(find.text('Passwords do not match'), findsOneWidget);

    fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'new server password');
    await tester.enterText(fields.at(1), 'new server password');
    await tester
        .ensureVisible(find.widgetWithText(FilledButton, 'Change password'));
    await tester.tap(find.widgetWithText(FilledButton, 'Change password'));
    await tester.pumpAndSettle();

    expect(service.pendingPasswordChange.value, isNull);
    expect(await completion, 'new server password');
    expect(adapter.requests, hasLength(1));
    final request = adapter.requests.single;
    expect(request.method, 'PUT');
    expect(request.path, '/api/v1/auth/password');
    expect(request.token, 'Bearer initial-token');
    expect(request.body['current_password'], 'password');
    expect(request.body['new_password'], 'new server password');
  });
}
