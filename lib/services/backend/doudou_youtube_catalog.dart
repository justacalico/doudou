void annotateYouTubeCatalog(dynamic node, String backendId) {
  if (node is Map) {
    if (node['videoId'] is String) {
      node['backendType'] = 'youtubeMusic';
      node['doudouBackendId'] = backendId;
    }
    for (final value in node.values) {
      annotateYouTubeCatalog(value, backendId);
    }
  } else if (node is List) {
    for (final value in node) {
      annotateYouTubeCatalog(value, backendId);
    }
  }
}

bool looksLikeUuid(String value) {
  return RegExp(
          r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$')
      .hasMatch(value);
}

List<Map<String, dynamic>> youtubeCatalogSongMaps(dynamic node) {
  final songs = <String, Map<String, dynamic>>{};

  void visit(dynamic value) {
    if (value is Map) {
      final videoId = value['videoId'];
      if (videoId is String && videoId.isNotEmpty && value['title'] != null) {
        songs[videoId] = Map<String, dynamic>.from(value);
      }
      for (final child in value.values) {
        visit(child);
      }
    } else if (value is List) {
      for (final child in value) {
        visit(child);
      }
    }
  }

  visit(node);
  return songs.values.toList();
}
