import 'package:doudou/services/doudou_api/version_compatibility.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('matches equal client and server versions', () {
    expect(
      compareServerVersions(
        clientVersion: '24.1.0',
        serverVersion: '24.1.0',
        minimumClientVersion: '24.1.0',
      ),
      ServerCompatibility.compatible,
    );
  });

  test('distinguishes newer client and newer server while compatible', () {
    expect(
      compareServerVersions(
        clientVersion: '24.2.0',
        serverVersion: '24.1.0',
        minimumClientVersion: '24.0.0',
      ),
      ServerCompatibility.clientNewer,
    );
    expect(
      compareServerVersions(
        clientVersion: '24.1.0',
        serverVersion: '24.2.0',
        minimumClientVersion: '24.0.0',
      ),
      ServerCompatibility.serverNewer,
    );
  });

  test('blocks clients below the minimum or across major versions', () {
    expect(
      compareServerVersions(
        clientVersion: '23.9.0',
        serverVersion: '24.1.0',
        minimumClientVersion: '24.0.0',
      ),
      ServerCompatibility.incompatible,
    );
    expect(
      compareServerVersions(
        clientVersion: '25.0.0',
        serverVersion: '24.1.0',
        minimumClientVersion: '24.0.0',
      ),
      ServerCompatibility.incompatible,
    );
  });

  test('rejects unparsable versions instead of guessing', () {
    expect(
      compareServerVersions(
        clientVersion: 'dev',
        serverVersion: '24.1.0',
        minimumClientVersion: '24.0.0',
      ),
      ServerCompatibility.incompatible,
    );
  });
}
