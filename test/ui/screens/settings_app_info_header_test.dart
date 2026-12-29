import 'package:doudou/l10n/app_localizations.dart';
import 'package:doudou/ui/screens/Settings/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrap(Widget child) {
  return MaterialApp(
    locale: const Locale('en'),
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
    ],
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: child),
  );
}

void main() {
  testWidgets(
      'AppInfoHeader shows the app name and version without a nightly badge',
      (tester) async {
    await tester.pumpWidget(
      _wrap(const AppInfoHeader(version: '24.0.0')),
    );
    await tester.pumpAndSettle();

    expect(find.text('Doudou'), findsOneWidget);
    expect(find.text('24.0.0'), findsOneWidget);
    expect(find.byIcon(Icons.nights_stay), findsNothing);
    expect(find.text('Nightly build'), findsNothing);
  });
}
