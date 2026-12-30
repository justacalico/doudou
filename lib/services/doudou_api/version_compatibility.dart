enum ServerCompatibility {
  compatible,
  clientNewer,
  serverNewer,
  incompatible,
}

List<int>? _parseVersion(String value) {
  final parts = value.split('.');
  if (parts.length < 2 || parts.length > 3) return null;
  final out = <int>[];
  for (final part in parts) {
    final number = int.tryParse(part.split('+').first.split('-').first);
    if (number == null) return null;
    out.add(number);
  }
  while (out.length < 3) {
    out.add(0);
  }
  return out;
}

int _compare(List<int> a, List<int> b) {
  for (var i = 0; i < 3; i++) {
    if (a[i] != b[i]) return a[i].compareTo(b[i]);
  }
  return 0;
}

ServerCompatibility compareServerVersions({
  required String clientVersion,
  required String serverVersion,
  required String minimumClientVersion,
}) {
  final client = _parseVersion(clientVersion);
  final server = _parseVersion(serverVersion);
  final minimum = _parseVersion(minimumClientVersion);
  if (client == null || server == null || minimum == null) {
    return ServerCompatibility.incompatible;
  }
  if (_compare(client, minimum) < 0 || client[0] != server[0]) {
    return ServerCompatibility.incompatible;
  }
  final comparison = _compare(client, server);
  if (comparison == 0) return ServerCompatibility.compatible;
  return comparison > 0
      ? ServerCompatibility.clientNewer
      : ServerCompatibility.serverNewer;
}
