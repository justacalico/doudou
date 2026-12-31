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

  test('doudou event stream reconnects back off exponentially', () {
    expect(doudouEventsReconnectDelay(1), const Duration(seconds: 5));
    expect(doudouEventsReconnectDelay(2), const Duration(seconds: 10));
    expect(doudouEventsReconnectDelay(3), const Duration(seconds: 20));
    expect(doudouEventsReconnectDelay(6), const Duration(seconds: 160));
    expect(doudouEventsReconnectDelay(7), const Duration(seconds: 160));
    expect(doudouEventsReconnectDelay(20), const Duration(seconds: 160));
  });

  test('library sync retries back off and cap at one minute', () {
    expect(librarySyncFailureRetryDelay(1), const Duration(seconds: 15));
    expect(librarySyncFailureRetryDelay(2), const Duration(seconds: 30));
    expect(librarySyncFailureRetryDelay(3), const Duration(seconds: 60));
    expect(librarySyncFailureRetryDelay(4), const Duration(seconds: 60));
    expect(librarySyncFailureRetryDelay(20), const Duration(seconds: 60));
  });
}
