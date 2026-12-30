import 'package:doudou/services/library_sync_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('server events map to the cache sections they invalidate', () {
    expect(libraryKindsForServerEvent('favorites'), {LibraryKind.songs});
    expect(libraryKindsForServerEvent('playlists'), {LibraryKind.playlists});
    expect(libraryKindsForServerEvent('resync'), LibraryKind.values.toSet());
    expect(libraryKindsForServerEvent('downloads'), isEmpty);
    expect(libraryKindsForServerEvent('ready'), isEmpty);
  });
}
