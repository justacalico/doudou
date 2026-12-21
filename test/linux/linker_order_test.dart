import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String linuxLinkOptions() {
  final cmakeLists = File('linux/CMakeLists.txt').readAsStringSync();
  final match = RegExp(
    r'target_link_options\(\s*\$\{BINARY_NAME\}\s+PRIVATE(?<args>.*?)\)',
    dotAll: true,
  ).firstMatch(cmakeLists);

  expect(match, isNotNull, reason: 'linux executable has no link options');
  return match!.namedGroup('args')!;
}

void main() {
  test('linux cmake version supports target link options', () {
    final cmakeLists = File('linux/CMakeLists.txt').readAsStringSync();
    final match = RegExp(
      r'cmake_minimum_required\(VERSION\s+(\d+)\.(\d+)',
    ).firstMatch(cmakeLists);

    expect(match, isNotNull);
    final major = int.parse(match!.group(1)!);
    final minor = int.parse(match.group(2)!);
    expect(major * 100 + minor, greaterThanOrEqualTo(313));
  });

  test('linux executable forces libgcc_s to stay linked', () {
    final args = linuxLinkOptions();
    final noAsNeeded = args.indexOf('"LINKER:--no-as-needed"');
    final gcc = args.indexOf('"-lgcc_s"');
    final asNeeded = args.indexOf('"LINKER:--as-needed"');

    expect(noAsNeeded, isNonNegative);
    expect(gcc, greaterThan(noAsNeeded));
    expect(asNeeded, greaterThan(gcc));
  });

  test('libgcc_s is a dependency ahead of the flutter engine', () {
    final args = linuxLinkOptions();
    final dir = Directory.systemTemp.createTempSync('doudou_link_order_');
    final buildDir = Directory('${dir.path}/build');

    try {
      File('${dir.path}/CMakeLists.txt').writeAsStringSync('''
cmake_minimum_required(VERSION 3.13)
project(link_order_fixture CXX)
set(BINARY_NAME doudou)
add_library(flutter SHARED flutter.cc)
add_executable(\${BINARY_NAME} main.cc)
target_link_options(\${BINARY_NAME} PRIVATE$args)
target_link_libraries(\${BINARY_NAME} PRIVATE flutter)
''');
      File('${dir.path}/flutter.cc')
          .writeAsStringSync('extern "C" void flutter_marker() {}\n');
      File('${dir.path}/main.cc').writeAsStringSync('''
extern "C" void flutter_marker();
int main() {
  flutter_marker();
  return 0;
}
''');

      final configure = Process.runSync(
        'cmake',
        ['-S', dir.path, '-B', buildDir.path],
      );
      expect(
        configure.exitCode,
        0,
        reason: '${configure.stdout}\n${configure.stderr}',
      );

      final build = Process.runSync('cmake', ['--build', buildDir.path]);
      expect(build.exitCode, 0, reason: '${build.stdout}\n${build.stderr}');

      final readelf =
          Process.runSync('readelf', ['-d', '${buildDir.path}/doudou']);
      expect(
        readelf.exitCode,
        0,
        reason: '${readelf.stdout}\n${readelf.stderr}',
      );

      final needed = RegExp(r'Shared library: \[(.*?)\]')
          .allMatches(readelf.stdout as String)
          .map((match) => match.group(1)!)
          .toList();
      expect(needed, contains('libgcc_s.so.1'));
      expect(needed, contains('libflutter.so'));
      expect(
        needed.indexOf('libgcc_s.so.1'),
        lessThan(needed.indexOf('libflutter.so')),
        reason: needed.join(', '),
      );
    } finally {
      dir.deleteSync(recursive: true);
    }
  }, skip: !Platform.isLinux);
}
