import 'dart:convert';

import 'package:doudou/services/doudou_api/lan_discovery.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parses a LAN discovery response', () {
    final server = parseDoudouLanResponse(
      utf8.encode(jsonEncode({
        'name': 'Doudou server',
        'server_version': '24.1.0',
        'api_version': '1.0.0',
        'port': 8461,
      })),
      '192.168.1.20',
    );

    expect(server, isNotNull);
    expect(server!.host, '192.168.1.20');
    expect(server.port, 8461);
    expect(server.urlAuthority, '192.168.1.20:8461');
    expect(
        lanServerLabel(server), 'Doudou server (24.1.0) - 192.168.1.20:8461');
  });

  test('rejects malformed LAN discovery responses', () {
    expect(parseDoudouLanResponse(utf8.encode('noise'), 'host'), isNull);
    expect(parseDoudouLanResponse(utf8.encode('{"port":0}'), 'host'), isNull);
  });
}
