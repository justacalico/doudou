import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('application id remains unchanged on every platform', () {
    final files = {
      'android/app/build.gradle': 'applicationId "gitlab.openlyst.doudou"',
      'linux/CMakeLists.txt': 'set(APPLICATION_ID "gitlab.openlyst.doudou")',
      'macos/Runner/Configs/AppInfo.xcconfig':
          'PRODUCT_BUNDLE_IDENTIFIER = gitlab.openlyst.doudou',
      'ios/Runner.xcodeproj/project.pbxproj':
          'PRODUCT_BUNDLE_IDENTIFIER = gitlab.openlyst.doudou;',
      'scripts/ci.env': 'APP_ID=gitlab.openlyst.doudou',
    };

    for (final entry in files.entries) {
      final content = File(entry.key).readAsStringSync();
      expect(content, contains(entry.value), reason: entry.key);
    }
  });

  test('packaging metadata uses the solo maintainer identity', () {
    final expectations = {
      'linux/packaging/deb/make_config.yaml': 'name: HttpAnimations',
      'linux/packaging/rpm/make_config.yaml': 'vendor: HttpAnimations',
      'windows/packaging/exe/make_config.yaml': 'publisher: HttpAnimations',
      'windows/packaging/exe/inno_setup.iss': 'AppPublisher=HttpAnimations',
      '.github/workflows/build.yml': 'AppPublisher=HttpAnimations',
    };

    for (final entry in expectations.entries) {
      final content = File(entry.key).readAsStringSync();
      expect(content, contains(entry.value), reason: entry.key);
    }
    expect(
      File('windows/packaging/exe/inno_setup.iss').readAsStringSync(),
      isNot(contains('openlyst.ink')),
    );
  });

  test('merge request build banners are removed from the app', () {
    expect(
      File('lib/ui/widgets/dev_merge_request_dialog.dart').existsSync(),
      isFalse,
    );
    for (final file
        in Directory('lib').listSync(recursive: true).whereType<File>()) {
      final content = file.readAsStringSync();
      for (final removed in [
        'DevMergeRequestDialog',
        'DevMergeRequestWrapper',
        'MERGE_REQUEST_ID',
        'MERGE_REQUEST_URL',
      ]) {
        expect(content, isNot(contains(removed)), reason: file.path);
      }
    }
  });

  test('nightly build infrastructure is removed from the app', () {
    expect(
        File('lib/ui/widgets/nightly_build_badge.dart').existsSync(), isFalse);
    expect(File('test/ui/widgets/nightly_build_badge_test.dart').existsSync(),
        isFalse);
    for (final file
        in Directory('lib').listSync(recursive: true).whereType<File>()) {
      final content = file.readAsStringSync();
      for (final removed in [
        'NightlyBuildBadge',
        'kIsNightly',
        'isNightlyBuild',
        'nightlyBuild',
      ]) {
        expect(content, isNot(contains(removed)), reason: file.path);
      }
    }
  });

  test('active project files do not link to openlyst.ink', () {
    final paths = [
      'lib',
      'landing/index.html',
      'landing/app.js',
      'landing/styles.css',
      'README.md',
      'PRIVACY_POLICY.md',
      '.github/workflows',
      '.gitlab-ci.yml',
      'linux/packaging',
      'windows/packaging',
    ];

    for (final path in paths) {
      final type = FileSystemEntity.typeSync(path);
      final files = type == FileSystemEntityType.directory
          ? Directory(path)
              .listSync(recursive: true)
              .whereType<File>()
              .where((file) => !file.path.contains('/build/'))
          : [File(path)];
      for (final file in files) {
        expect(
          file.readAsStringSync(),
          isNot(contains('openlyst.ink')),
          reason: file.path,
        );
      }
    }
  });
}
