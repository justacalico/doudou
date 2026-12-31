import 'package:doudou/models/server.dart';
import 'package:doudou/services/feature_flags.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('doudou server can be hidden behind its feature flag', () {
    final types = availableServerTypes(
      playStore: false,
      youtubeMusicUnlocked: true,
      doudouEnabled: false,
    );
    expect(types, isNot(contains(ServerType.doudou)));
    expect(types, contains(ServerType.subsonic));
  });

  test('doudou server is available when the feature flag is enabled', () {
    final types = availableServerTypes(
      playStore: false,
      youtubeMusicUnlocked: true,
      doudouEnabled: true,
    );
    expect(types, contains(ServerType.doudou));
  });

  test('play store builds still hide locked youtube music', () {
    final types = availableServerTypes(
      playStore: true,
      youtubeMusicUnlocked: false,
    );
    expect(types, isNot(contains(ServerType.youtubeMusic)));
  });

  test('doudou server is listed first in the provider picker', () {
    final types = availableServerTypes(
      playStore: false,
      youtubeMusicUnlocked: true,
      doudouEnabled: true,
    );
    expect(types.first, ServerType.doudou);
  });
}
