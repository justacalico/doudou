import '../models/server.dart';

const doudouServerFeatureEnabled = bool.fromEnvironment(
  'DOUDOU_SERVER_ENABLED',
  defaultValue: true,
);

List<ServerType> availableServerTypes({
  required bool playStore,
  required bool youtubeMusicUnlocked,
  bool doudouEnabled = doudouServerFeatureEnabled,
}) {
  return ServerType.values.where((type) {
    if (type == ServerType.youtubeMusic && playStore && !youtubeMusicUnlocked) {
      return false;
    }
    if (type == ServerType.doudou && !doudouEnabled) return false;
    return true;
  }).toList();
}
