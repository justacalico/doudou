import 'dart:convert';
import '/utils/app_l10n.dart';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../design/doudou_colors.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:path_provider/path_provider.dart';

import '/ui/screens/Settings/settings_screen_controller.dart';
import '/models/server.dart';
import '/ui/widgets/loader.dart';
import '/utils/helper.dart';
import '../../services/export_service.dart';
import '../../services/permission_service.dart';
import 'common_dialog_widget.dart';
import '/utils/server_storage.dart';

class BackupDialog extends StatelessWidget {
  const BackupDialog({super.key});

  @override
  Widget build(BuildContext context) {
    final backupDialogController = Get.put(BackupDialogController());
    return CommonDialog(
      child: Container(
        height: GetPlatform.isAndroid ? 350 : 300,
        padding:
            const EdgeInsets.only(top: 20, bottom: 30, left: 20, right: 20),
        child: Stack(
          children: [
            Column(crossAxisAlignment: CrossAxisAlignment.center, children: [
              Container(
                padding: const EdgeInsets.only(bottom: 10.0, top: 10),
                child: Text(
                  context.l10n.backupAppData,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              Expanded(
                child: SizedBox(
                  height: 100,
                  child: Center(
                      child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Obx(() => (backupDialogController.scanning.isTrue ||
                              backupDialogController.backupRunning.isTrue)
                          ? const LoadingIndicator()
                          : const SizedBox.shrink()),
                      const SizedBox(
                        height: 10,
                      ),
                      Column(
                        children: [
                          Obx(() => Text(
                                backupDialogController.scanning.isTrue
                                    ? context.l10n.scanning
                                    : backupDialogController
                                            .backupRunning.isTrue
                                        ? context.l10n.backupInProgress
                                        : backupDialogController
                                                .isbackupCompleted.isTrue
                                            ? context.l10n.backupMsg
                                            : context.l10n.letsStrart,
                                textAlign: TextAlign.center,
                              )),
                          if (GetPlatform.isAndroid)
                            Obx(() => (backupDialogController
                                    .isDownloadedfilesSeclected.isTrue)
                                ? Padding(
                                    padding: const EdgeInsets.only(top: 8.0),
                                    child: Text(
                                      context.l10n.androidBackupWarning,
                                      textAlign: TextAlign.center,
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleSmall!
                                          .copyWith(
                                              fontWeight: FontWeight.bold),
                                    ),
                                  )
                                : const SizedBox.shrink())
                        ],
                      )
                    ],
                  )),
                ),
              ),
              if (!GetPlatform.isDesktop)
                Obx(() => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8.0),
                      child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Checkbox(
                              value: backupDialogController
                                  .isDownloadedfilesSeclected.value,
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(5)),
                              onChanged:
                                  backupDialogController.scanning.isTrue ||
                                          backupDialogController
                                              .backupRunning.isTrue ||
                                          backupDialogController
                                              .isbackupCompleted.isTrue
                                      ? null
                                      : (bool? value) {
                                          backupDialogController
                                              .isDownloadedfilesSeclected
                                              .value = value!;
                                        },
                            ),
                            Text(context.l10n.includeDownloadedFiles),
                          ]),
                    )),
              SizedBox(
                width: double.maxFinite,
                child: Align(
                  child: Container(
                    decoration: BoxDecoration(
                        color: context.doudouColors.accentPrimary,
                        borderRadius: BorderRadius.circular(10)),
                    child: InkWell(
                      onTap: () {
                        if (backupDialogController.isbackupCompleted.isTrue) {
                          Navigator.of(context).pop();
                        } else {
                          backupDialogController.backup();
                        }
                      },
                      child: Obx(
                        () => Visibility(
                          visible:
                              !(backupDialogController.backupRunning.isTrue ||
                                  backupDialogController.scanning.isTrue),
                          replacement: const SizedBox(
                            height: 40,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 15.0, vertical: 10),
                            child: Obx(
                              () => Text(
                                backupDialogController.isbackupCompleted.isTrue
                                    ? context.l10n.close
                                    : context.l10n.backup,
                                style: TextStyle(
                                    color: context.doudouColors.onAccent),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ]),
          ],
        ),
      ),
    );
  }
}

class BackupDialogController extends GetxController {
  final scanning = false.obs;
  final isbackupCompleted = false.obs;
  final backupRunning = false.obs;
  final isDownloadedfilesSeclected = false.obs;
  List<String> filesToExport = [];
  final supportDirPath = Get.find<SettingsScreenController>().supportDirPath;

  Future<void> scanFilesToBackup() async {
    final settings = Get.find<SettingsScreenController>();
    final dbDir = await settings.dbDir;
    final scanned = await processDirectoryInIsolate(dbDir);
    final doudouServerIds = settings.allServers
        .where((server) => server.type == ServerType.doudou)
        .map((server) => server.id)
        .toSet();
    filesToExport.addAll(scanned.where((path) {
      final name = path.split(GetPlatform.isWindows ? '\\' : '/').last;
      return !doudouServerIds
          .any((id) => hiveFileBelongsToServer(name, id));
    }));
    if (isDownloadedfilesSeclected.value) {
      List<String> downlodedSongFilePaths = Hive.box(songDownloadsBoxName(currentServerId()))
          .values
          .map<String>((data) => data['url'])
          .toList();
      filesToExport.addAll(downlodedSongFilePaths);
      try {
        filesToExport.addAll(await processDirectoryInIsolate(
            "$supportDirPath/thumbnails",
            extensionFilter: ".png"));
      } catch (e) {
        printERROR(e);
      }
    }
  }

  Future<void> backup() async {
    scanning.value = true;
    await Future.delayed(const Duration(seconds: 4));
    await scanFilesToBackup();
    scanning.value = false;

    backupRunning.value = true;
    final fileName =
        '${DateTime.now().millisecondsSinceEpoch.toString()}.hmb';
    try {
      if (GetPlatform.isAndroid) {
        final exportDirPath = await ExportService.pickExportFolder(
            dialogTitle: l10nFromPrefs().selectBackupFolder);
        if (exportDirPath == null) {
          backupRunning.value = false;
          return;
        }
        final tempDir = await getTemporaryDirectory();
        final zipPath = '${tempDir.path}/$fileName';
        await compressFilesInBackground(filesToExport, zipPath);
        await ExportService.copyToExportLocation(
            zipPath, fileName, exportDirPath);
        await File(zipPath).delete();
      } else if (GetPlatform.isIOS) {
        final tempDir = await getTemporaryDirectory();
        final zipPath = '${tempDir.path}/$fileName';
        await compressFilesInBackground(filesToExport, zipPath);
        final saved = await FilePicker.platform.saveFile(
          dialogTitle: l10nFromPrefs().saveBackupFile,
          fileName: fileName,
          bytes: await File(zipPath).readAsBytes(),
        );
        await File(zipPath).delete();
        if (saved == null) {
          backupRunning.value = false;
          return;
        }
      } else {
        if (!await PermissionService.getExtStoragePermission()) {
          backupRunning.value = false;
          return;
        }
        final exportDirPath = await ExportService.pickExportFolder(
            dialogTitle: l10nFromPrefs().selectBackupFolder);
        if (exportDirPath == null) {
          backupRunning.value = false;
          return;
        }
        await compressFilesInBackground(
            filesToExport, '$exportDirPath/$fileName');
      }
      backupRunning.value = false;
      isbackupCompleted.value = true;
    } catch (e) {
      printERROR('Error during backup: $e');
      backupRunning.value = false;
    }
  }
}

// Function to convert file paths to base64-encoded file data
List<String> filePathsToBase64(List<String> filePaths) {
  List<String> base64Data = [];

  for (String path in filePaths) {
    try {
      // Read the file data as bytes
      File file = File(path);
      List<int> fileData = file.readAsBytesSync();
      // Convert bytes to base64
      String base64String = base64Encode(fileData);
      base64Data.add(base64String);
    } catch (e) {
      printERROR('Error reading file $path: $e');
    }
  }

  return base64Data;
}

// Function to convert file paths to file data (List<int>)
List<List<int>> filePathsToFileData(List<String> filePaths) {
  List<List<int>> filesData = [];

  for (String path in filePaths) {
    try {
      // Read the file data as bytes
      File file = File(path);
      List<int> fileData = file.readAsBytesSync();
      filesData.add(fileData);
    } catch (e) {
      printERROR('Error reading file $path: $e');
    }
  }

  return filesData;
}

// Function to compress files (to be used with compute or isolate)
void _compressFiles(Map<String, dynamic> params) {
  final List<List<int>> filesData = params['filesData'];
  final List<String> fileNames = params['fileNames'];
  final String zipFilePath = params['zipFilePath'];

  final archive = Archive();

  for (int i = 0; i < filesData.length; i++) {
    final fileData = filesData[i];
    final fileName = fileNames[i];
    final file = ArchiveFile(fileName, fileData.length, fileData);
    archive.addFile(file);
  }

  final encoder = ZipEncoder();
  final zipFile = File(zipFilePath);
  zipFile.writeAsBytesSync(encoder.encode(archive)!);
}

// Example usage
Future<void> compressFilesInBackground(
    List<String> filePaths, String zipFilePath) async {
  // Convert file paths to file data
  final List<List<int>> filesData = filePathsToFileData(filePaths);
  final List<String> fileNames = filePaths
      .map((path) => path.split(GetPlatform.isWindows ? '\\' : '/').last)
      .toList();

  printINFO(fileNames);
  // Use compute to run the compression in the background
  await compute(_compressFiles, {
    'filesData': filesData,
    'fileNames': fileNames,
    'zipFilePath': zipFilePath,
  });
}

Future<List<String>> processDirectoryInIsolate(String dbDir,
    {String extensionFilter = ".hive"}) async {
  // Use Isolate.run to execute the function in a new isolate
  return await Isolate.run(() async {
    // List files in the directory
    final filesEntityList =
        await Directory(dbDir).list(recursive: false).toList();

    // Filter out .hive files
    final filesPath = filesEntityList
        .whereType<File>() // Ensure we only work with files
        .map((entity) {
          if (entity.path.endsWith(extensionFilter)) return entity.path;
        })
        .whereType<String>()
        .toList();

    return filesPath;
  });
}
