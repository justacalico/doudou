import 'dart:io';

import 'package:doudou/models/server.dart';
import 'package:doudou/ui/screens/Settings/settings_screen_controller.dart';
import 'package:doudou/ui/widgets/backup_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';

import '../../fakes.dart';

class _BackupSettings extends FakeSettingsScreenController {
  _BackupSettings(this.dir);

  final String dir;

  @override
  String get supportDirPath => dir;

  @override
  Future<String> get dbDir async => dir;
}

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('backup_dialog_test_');
    Hive.init(dir.path);
    await Hive.openBox('AppPrefs');
  });

  tearDown(() async {
    Get.reset();
    await Hive.close();
    await dir.delete(recursive: true);
  });

  Future<void> writeHiveFile(String name) =>
      File('${dir.path}/$name').writeAsBytes([1, 2, 3]);

  test('scanFilesToBackup excludes hive boxes of doudou servers', () async {
    final settings = _BackupSettings(dir.path);
    settings.servers.addAll([
      SettingsServer(
          id: 111, name: 'Doudou', type: ServerType.doudou, serverUrl: 'http://x'),
      SettingsServer(
          id: 222, name: 'Jellyfin', type: ServerType.jellyfin, serverUrl: 'http://y'),
    ]);
    Get.put<SettingsScreenController>(settings);

    await writeHiveFile('AppPrefs.hive');
    await writeHiveFile('LIBFAV.hive');
    await writeHiveFile('LIBFAV_s_111.hive');
    await writeHiveFile('s_111_playlist_songs_pl1.hive');
    await writeHiveFile('LibrarySongsCache_s_111.hive');
    await writeHiveFile('LIBFAV_s_222.hive');
    await writeHiveFile('s_222_playlist_songs_pl2.hive');

    final controller = BackupDialogController();
    await controller.scanFilesToBackup();

    final names =
        controller.filesToExport.map((p) => p.split('/').last).toSet();
    expect(names, containsAll(['AppPrefs.hive', 'LIBFAV.hive']));
    expect(names, containsAll(['LIBFAV_s_222.hive', 's_222_playlist_songs_pl2.hive']));
    expect(names, isNot(contains('LIBFAV_s_111.hive')));
    expect(names, isNot(contains('s_111_playlist_songs_pl1.hive')));
    expect(names, isNot(contains('LibrarySongsCache_s_111.hive')));
  });

  test('scanFilesToBackup keeps everything when no doudou server exists', () async {
    final settings = _BackupSettings(dir.path);
    settings.servers.add(SettingsServer(
        id: 222, name: 'Jellyfin', type: ServerType.jellyfin, serverUrl: 'http://y'));
    Get.put<SettingsScreenController>(settings);

    await writeHiveFile('LIBFAV_s_222.hive');
    await writeHiveFile('LIBFAV_s_111.hive');

    final controller = BackupDialogController();
    await controller.scanFilesToBackup();

    final names =
        controller.filesToExport.map((p) => p.split('/').last).toSet();
    expect(names, containsAll(['LIBFAV_s_222.hive', 'LIBFAV_s_111.hive']));
  });
}
