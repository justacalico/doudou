import 'dart:typed_data';

import 'package:doudou/l10n/app_localizations.dart';
import 'package:doudou/models/server.dart';
import 'package:doudou/services/backend/doudou_server_backend.dart';
import 'package:doudou/services/doudou_api/models.dart';
import 'package:doudou/services/doudou_api/token_store.dart';
import 'package:doudou/ui/screens/Settings/doudou_server_admin.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

void main() {
  test('ios, android, and macos do not filter by the unknown hmb type', () {
    for (final query in [
      HmbImportPickerQuery.forPlatform(
          isAndroid: true, isIOS: false, isMacOS: false),
      HmbImportPickerQuery.forPlatform(
          isAndroid: false, isIOS: true, isMacOS: false),
      HmbImportPickerQuery.forPlatform(
          isAndroid: false, isIOS: false, isMacOS: true),
    ]) {
      expect(query.type, FileType.any);
      expect(query.allowedExtensions, isNull);
    }
  });

  test('windows and linux keep the hmb extension filter', () {
    final query = HmbImportPickerQuery.forPlatform(
      isAndroid: false,
      isIOS: false,
      isMacOS: false,
    );
    expect(query.type, FileType.custom);
    expect(query.allowedExtensions, ['hmb']);
  });

  test('only names ending in .hmb count as backups', () {
    expect(isHmbBackupName('1795236666766.hmb'), isTrue);
    expect(isHmbBackupName('Backup.HMB'), isTrue);
    expect(isHmbBackupName('folder/backup.hmb'), isTrue);
    expect(isHmbBackupName('photo.jpg'), isFalse);
    expect(isHmbBackupName('backup.hmb.zip'), isFalse);
    expect(isHmbBackupName('hmb'), isFalse);
    expect(isHmbBackupName('.hmb'), isFalse);
    expect(isHmbBackupName('backup.'), isFalse);
  });

  group('import backup picker', () {
    late _RecordingPicker picker;
    FilePicker? previous;

    setUp(() {
      try {
        previous = FilePicker.platform;
      } catch (_) {
        previous = null;
      }
      picker = _RecordingPicker();
      FilePicker.platform = picker;
    });

    tearDown(() {
      final saved = previous;
      if (saved != null) FilePicker.platform = saved;
    });

    testWidgets('asks the host picker for hmb without a type it does not know',
        (tester) async {
      final backend = _ImportBackend();
      await tester
          .pumpWidget(_wrap(DoudouServerAdminSection(backend: backend)));
      await tester.pumpAndSettle();

      picker.result = FilePickerResult([
        PlatformFile(
            name: 'photo.jpg', size: 4, bytes: Uint8List.fromList([1])),
      ]);
      await tester.tap(find.text('Import backup (.hmb)'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      final expected = HmbImportPickerQuery.forPlatform(
        isAndroid: GetPlatform.isAndroid,
        isIOS: GetPlatform.isIOS,
        isMacOS: GetPlatform.isMacOS,
      );
      expect(picker.type, expected.type);
      expect(picker.allowedExtensions, expected.allowedExtensions);
      expect(picker.withData, isTrue);
      expect(find.text('Select a .hmb backup'), findsOneWidget);
      expect(backend.imported, isNull);
      await tester.pumpAndSettle();
    });

    testWidgets('uploads the bytes of a picked hmb backup', (tester) async {
      final backend = _ImportBackend();
      await tester
          .pumpWidget(_wrap(DoudouServerAdminSection(backend: backend)));
      await tester.pumpAndSettle();

      final bytes = Uint8List.fromList([9, 8, 7]);
      picker.result = FilePickerResult([
        PlatformFile(
            name: '1795236666766.hmb', size: bytes.length, bytes: bytes),
      ]);
      await tester.tap(find.text('Import backup (.hmb)'));
      await tester.pumpAndSettle();

      expect(backend.imported, bytes);
      expect(backend.importedUser, isNull);
      expect(find.text('Imported 2, skipped 0, duplicates 1, failed 0'),
          findsOneWidget);
    });
  });
}

class _RecordingPicker extends FilePicker {
  FilePickerResult? result;
  FileType? type;
  List<String>? allowedExtensions;
  bool? withData;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 30,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    this.type = type;
    this.allowedExtensions = allowedExtensions;
    this.withData = withData;
    return result;
  }
}

class _ImportBackend extends DoudouServerBackend {
  _ImportBackend()
      : super(
          SettingsServer(
            id: 1,
            name: 'Doudou',
            type: ServerType.doudou,
            serverUrl: 'http://x',
          ),
          tokenStore: MemoryDoudouTokenStore(),
        );

  List<int>? imported;
  String? importedUser;

  @override
  Future<ApiUser> currentUser() async =>
      ApiUser(id: 'u1', username: 'bob', role: 'user');

  @override
  Future<ApiImportReport> importHmbBackup(List<int> bytes,
      {String? userId}) async {
    imported = bytes;
    importedUser = userId;
    return ApiImportReport(
      imported: 2,
      skipped: 0,
      duplicates: 1,
      failed: 0,
    );
  }
}

Widget _wrap(Widget child) {
  return MaterialApp(
    locale: const Locale('en'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: child),
  );
}
