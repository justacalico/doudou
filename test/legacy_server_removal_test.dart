import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('native runners no longer host the removed Dart sync server', () {
    final files = [
      'windows/runner/main.cpp',
      'windows/runner/flutter_window.h',
      'windows/runner/flutter_window.cpp',
      'linux/main.cc',
      'linux/my_application.cc',
      'linux/my_application.h',
      'macos/Runner/AppDelegate.swift',
      'macos/Runner/MainFlutterWindow.swift',
    ];

    for (final path in files) {
      final contents = File(path).readAsStringSync();
      expect(contents, isNot(contains('-server')), reason: path);
      expect(contents, isNot(contains('server_mode')), reason: path);
      expect(contents, isNot(contains('isServerMode')), reason: path);
      expect(contents, isNot(contains('headlessEngine')), reason: path);
    }
  });

  test('Dart entrypoint no longer references the removed sync server', () {
    final main = File('lib/main.dart').readAsStringSync();

    expect(main, isNot(contains('runDoudouServer')));
    expect(main, isNot(contains('isServerInvocation')));
    expect(File('lib/server.dart').existsSync(), isFalse);
    expect(File('bin/doudou_server.dart').existsSync(), isFalse);
  });
}
