import 'package:dio/dio.dart';

const doudouGitLabUrl = 'https://gitlab.com/Openlyst/doudou';
const doudouReleasesUrl = '$doudouGitLabUrl/-/releases';
const _releasesApiUrl =
    'https://gitlab.com/api/v4/projects/Openlyst%2Fdoudou/releases';

String doudouReleaseUrl(String version) => '$doudouReleasesUrl/v$version';

class GitLabUpdateChecker {
  GitLabUpdateChecker({Dio? dio, String? apiUrl})
      : _dio = dio ?? Dio(),
        _apiUrl = apiUrl ?? _releasesApiUrl;

  final Dio _dio;
  final String _apiUrl;

  Future<String?> checkForUpdate(String currentVersion) async {
    try {
      final latest = await _latestStableVersion();
      if (latest == null) return null;
      return _compareVersions(latest, currentVersion) > 0 ? latest : null;
    } catch (_) {
      return null;
    }
  }

  Future<String?> _latestStableVersion() async {
    var page = 1;
    List<int>? newest;
    var newestText = '';

    while (true) {
      final response = await _dio.get<dynamic>(
        _apiUrl,
        queryParameters: {
          'per_page': 100,
          'page': page,
          'order_by': 'released_at',
          'sort': 'desc',
        },
      );
      if (response.statusCode != 200 || response.data is! List) return null;
      final releases = response.data as List;
      for (final release in releases) {
        if (release is! Map) continue;
        final tag = release['tag_name'];
        if (tag is! String) continue;
        final parsed = _parseVersion(tag);
        if (parsed == null) continue;
        if (newest == null || _compareVersionParts(parsed, newest) > 0) {
          newest = parsed;
          newestText = parsed.join('.');
        }
      }
      if (releases.length < 100) return newestText.isEmpty ? null : newestText;
      page += 1;
    }
  }

  static List<int>? _parseVersion(String version) {
    final match = RegExp(r'^v?(\d+)\.(\d+)\.(\d+)(?:\+[0-9A-Za-z.-]+)?$')
        .firstMatch(version.trim());
    if (match == null) return null;
    return [
      int.parse(match.group(1)!),
      int.parse(match.group(2)!),
      int.parse(match.group(3)!),
    ];
  }

  static int _compareVersions(String left, String right) {
    final leftParts = _parseVersion(left);
    final rightParts = _parseVersion(right);
    if (leftParts == null || rightParts == null) return 0;
    return _compareVersionParts(leftParts, rightParts);
  }

  static int _compareVersionParts(List<int> left, List<int> right) {
    for (var i = 0; i < 3; i++) {
      if (left[i] != right[i]) return left[i].compareTo(right[i]);
    }
    return 0;
  }
}

Future<String?> newVersionCheck(
  String currentVersion, {
  Dio? dio,
  String? apiUrl,
}) {
  return GitLabUpdateChecker(dio: dio, apiUrl: apiUrl)
      .checkForUpdate(currentVersion);
}
