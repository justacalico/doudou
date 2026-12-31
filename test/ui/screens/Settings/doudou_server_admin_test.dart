import 'package:doudou/l10n/app_localizations.dart';
import 'package:doudou/models/server.dart';
import 'package:doudou/services/backend/doudou_server_backend.dart';
import 'package:doudou/services/doudou_api/models.dart';
import 'package:doudou/services/doudou_api/token_store.dart';
import 'package:doudou/ui/screens/Settings/doudou_server_admin.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _AdminBackend extends DoudouServerBackend {
  _AdminBackend({required this.me})
      : super(
          SettingsServer(
              id: 1, name: 'Doudou', type: ServerType.doudou, serverUrl: 'http://x'),
          tokenStore: MemoryDoudouTokenStore(),
        );

  ApiUser me;
  List<ApiUser> users = [];
  final created = <Map<String, String>>[];
  final updated = <Map<String, Object?>>[];
  final deleted = <String>[];

  @override
  Future<ApiUser> currentUser() async => me;

  @override
  Future<List<ApiUser>> serverUsers() async => users;

  @override
  Future<ApiUser> createServerUser({
    required String username,
    required String password,
    required String role,
  }) async {
    created.add({'username': username, 'password': password, 'role': role});
    final user = ApiUser(id: 'new', username: username, role: role);
    users = [...users, user];
    return user;
  }

  @override
  Future<ApiUser> updateServerUser(
    String id, {
    String? password,
    String? role,
    bool? disabled,
  }) async {
    updated.add({
      'id': id,
      'password': password,
      'role': role,
      'disabled': disabled,
    });
    final existing = users.firstWhere((u) => u.id == id);
    return ApiUser(
        id: id,
        username: existing.username,
        role: role ?? existing.role,
        disabled: disabled ?? existing.disabled);
  }

  @override
  Future<void> deleteServerUser(String id) async {
    deleted.add(id);
    users = users.where((u) => u.id != id).toList();
  }
}

ApiUser _admin() =>
    ApiUser(id: 'a1', username: 'admin', role: 'admin');

ApiUser _member() =>
    ApiUser(id: 'u1', username: 'bob', role: 'user');

Widget _wrap(Widget child) {
  return MaterialApp(
    locale: const Locale('en'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: child),
  );
}

void main() {
  testWidgets('non-admin can import but not manage accounts', (tester) async {
    final backend = _AdminBackend(me: _member());
    await tester.pumpWidget(_wrap(DoudouServerAdminSection(backend: backend)));
    await tester.pumpAndSettle();

    expect(find.text('Import backup (.hmb)'), findsOneWidget);
    expect(find.text('Manage accounts'), findsNothing);
  });

  testWidgets('admin sees manage accounts and import tiles', (tester) async {
    final backend = _AdminBackend(me: _admin());
    await tester.pumpWidget(_wrap(DoudouServerAdminSection(backend: backend)));
    await tester.pumpAndSettle();

    expect(find.text('Manage accounts'), findsOneWidget);
    expect(find.text('Import backup (.hmb)'), findsOneWidget);
  });

  testWidgets('accounts dialog lists users and creates an account',
      (tester) async {
    final backend = _AdminBackend(me: _admin())
      ..users = [_admin(), _member()];
    await tester.pumpWidget(
        _wrap(DoudouAccountsDialog(backend: backend)));
    await tester.pumpAndSettle();

    expect(find.text('admin'), findsOneWidget);
    expect(find.text('bob'), findsOneWidget);

    await tester.tap(find.text('Create account'));
    await tester.pumpAndSettle();

    await tester.enterText(
        find.widgetWithText(TextField, 'Username'), 'carol');
    await tester.enterText(
        find.widgetWithText(TextField, 'Password'), 'secret123');
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();

    expect(backend.created, [
      {'username': 'carol', 'password': 'secret123', 'role': 'user'},
    ]);
    expect(find.text('carol'), findsOneWidget);
  });

  testWidgets('accounts dialog disables and deletes a user', (tester) async {
    final backend = _AdminBackend(me: _admin())
      ..users = [_admin(), _member()];
    await tester.pumpWidget(
        _wrap(DoudouAccountsDialog(backend: backend)));
    await tester.pumpAndSettle();

    final bobTile = find.ancestor(
        of: find.text('bob'), matching: find.byType(ListTile));
    await tester.tap(find.descendant(
        of: bobTile, matching: find.byIcon(Icons.toggle_on_outlined)));
    await tester.pumpAndSettle();
    expect(backend.updated, [
      {'id': 'u1', 'password': null, 'role': null, 'disabled': true},
    ]);

    await tester.tap(find.descendant(
        of: bobTile, matching: find.byIcon(Icons.delete_outline)));
    await tester.pumpAndSettle();
    expect(find.text('Delete this account? This cannot be undone.'),
        findsOneWidget);
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(backend.deleted, ['u1']);
    expect(find.text('bob'), findsNothing);
  });

  testWidgets('import account dialog picks a target account', (tester) async {
    final backend = _AdminBackend(me: _admin())
      ..users = [_admin(), _member()];
    String? picked;
    await tester.pumpWidget(_wrap(Builder(builder: (context) {
      return TextButton(
        onPressed: () async {
          picked = await showDialog<String>(
            context: context,
            builder: (_) => DoudouImportAccountDialog(backend: backend),
          );
        },
        child: const Text('open'),
      );
    })));

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Choose which account this backup imports into'),
        findsOneWidget);

    await tester.tap(find.text('admin'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('bob').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Import'));
    await tester.pumpAndSettle();

    expect(picked, 'u1');
  });

  testWidgets('import account dialog cancel returns null', (tester) async {
    final backend = _AdminBackend(me: _admin())..users = [_admin()];
    String? picked = 'unset';
    await tester.pumpWidget(_wrap(Builder(builder: (context) {
      return TextButton(
        onPressed: () async {
          picked = await showDialog<String>(
            context: context,
            builder: (_) => DoudouImportAccountDialog(backend: backend),
          );
        },
        child: const Text('open'),
      );
    })));

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(picked, isNull);
  });

  testWidgets('editing a user sends role and optional password',
      (tester) async {
    final backend = _AdminBackend(me: _admin())
      ..users = [_admin(), _member()];
    await tester.pumpWidget(
        _wrap(DoudouAccountsDialog(backend: backend)));
    await tester.pumpAndSettle();

    final bobTile = find.ancestor(
        of: find.text('bob'), matching: find.byType(ListTile));
    await tester.tap(find.descendant(
        of: bobTile, matching: find.byIcon(Icons.edit_outlined)));
    await tester.pumpAndSettle();

    await tester.enterText(
        find.widgetWithText(TextField, 'New password (optional)'), 'newpass1');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(backend.updated, [
      {'id': 'u1', 'password': 'newpass1', 'role': 'user', 'disabled': null},
    ]);
  });
}
