import 'dart:io';

class DownloadStorageReport {
  const DownloadStorageReport({
    required this.totalRecords,
    required this.presentRecords,
    required this.missingRecords,
    required this.presentBytes,
  });

  final int totalRecords;
  final int presentRecords;
  final int missingRecords;
  final int presentBytes;
}

bool isLocalFilePath(String value) {
  if (value.startsWith('/')) return true;
  return RegExp(r'^[A-Za-z]:[\\/]').hasMatch(value);
}

String? downloadedSongPath(Map<dynamic, dynamic> song) {
  final direct = song['url']?.toString();
  if (direct != null && isLocalFilePath(direct)) return direct;
  final streamInfo = song['streamInfo'];
  if (streamInfo is List && streamInfo.length > 1 && streamInfo[1] is Map) {
    final path = (streamInfo[1] as Map)['url']?.toString();
    if (path != null && isLocalFilePath(path)) return path;
  }
  return null;
}

DownloadStorageReport inspectDownloadStorage(
  Iterable<Map<dynamic, dynamic>> songs, {
  bool Function(String path)? fileExists,
  int? Function(String path)? fileSize,
}) {
  final exists = fileExists ?? (path) => File(path).existsSync();
  final size = fileSize ??
      (path) {
        final file = File(path);
        return file.existsSync() ? file.lengthSync() : null;
      };
  var present = 0;
  var missing = 0;
  var bytes = 0;
  var total = 0;
  for (final song in songs) {
    total++;
    final path = downloadedSongPath(song);
    if (path != null && exists(path)) {
      present++;
      bytes += size(path) ?? 0;
    } else {
      missing++;
    }
  }
  return DownloadStorageReport(
    totalRecords: total,
    presentRecords: present,
    missingRecords: missing,
    presentBytes: bytes,
  );
}

List<Object> missingDownloadKeys(Map<dynamic, dynamic> songsByKey,
    {bool Function(String path)? fileExists}) {
  final exists = fileExists ?? (path) => File(path).existsSync();
  final missing = <Object>[];
  songsByKey.forEach((key, value) {
    if (value is! Map) {
      missing.add(key as Object);
      return;
    }
    final path = downloadedSongPath(value);
    if (path == null || !exists(path)) missing.add(key as Object);
  });
  return missing;
}

String formatStorageBytes(int bytes) {
  if (bytes >= 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }
  if (bytes >= 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '$bytes B';
}
