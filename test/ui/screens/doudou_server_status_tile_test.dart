import 'package:doudou/l10n/app_localizations.dart';
import 'package:doudou/services/doudou_api/version_compatibility.dart';
import 'package:doudou/ui/screens/Settings/doudou_server_status_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrap(Widget child) => MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: child),
    );

void main() {
  testWidgets('shows an incompatible server warning', (tester) async {
    await tester.pumpWidget(_wrap(const DoudouServerStatusTile(
      compatibility: ServerCompatibility.incompatible,
      securityWarnings: [],
      updateAvailable: false,
    )));

    expect(
        find.text(
            'This client and server are not compatible. Update before continuing.'),
        findsOneWidget);
    expect(find.byIcon(Icons.error_outline), findsOneWidget);
  });

  testWidgets('shows update and plain HTTP warnings', (tester) async {
    await tester.pumpWidget(_wrap(const DoudouServerStatusTile(
      compatibility: ServerCompatibility.serverNewer,
      securityWarnings: ['plain_http_public_url'],
      updateAvailable: true,
      latestVersion: '24.2.0',
    )));

    expect(find.text('Server version mismatch'), findsOneWidget);
    expect(find.textContaining('The server is newer than this client'),
        findsOneWidget);
    expect(find.textContaining('A server update is available: 24.2.0'),
        findsOneWidget);
    expect(find.textContaining('plain HTTP'), findsOneWidget);
  });

  testWidgets('stays hidden for a compatible server without warnings',
      (tester) async {
    await tester.pumpWidget(_wrap(const DoudouServerStatusTile(
      compatibility: ServerCompatibility.compatible,
      securityWarnings: [],
      updateAvailable: false,
    )));

    expect(find.byType(ListTile), findsNothing);
  });
}
