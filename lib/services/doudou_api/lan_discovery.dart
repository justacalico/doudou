import 'dart:async';
import 'dart:convert';
import 'dart:io';

const doudouLanDiscoveryPort = 8462;
const doudouLanDiscoveryRequest = 'DOUDOU_DISCOVER_V1';

class DoudouLanServer {
  DoudouLanServer({
    required this.host,
    required this.port,
    required this.name,
    required this.serverVersion,
    required this.apiVersion,
  });

  final String host;
  final int port;
  final String name;
  final String serverVersion;
  final String apiVersion;

  String get urlAuthority => port == 80 || port == 443 ? host : '$host:$port';
}

DoudouLanServer? parseDoudouLanResponse(List<int> bytes, String host) {
  try {
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map) return null;
    final port = (decoded['port'] as num?)?.toInt();
    if (port == null || port <= 0 || port > 65535) return null;
    return DoudouLanServer(
      host: host,
      port: port,
      name: decoded['name']?.toString() ?? 'Doudou server',
      serverVersion: decoded['server_version']?.toString() ?? '',
      apiVersion: decoded['api_version']?.toString() ?? '',
    );
  } catch (_) {
    return null;
  }
}

String lanServerLabel(DoudouLanServer server) {
  final version =
      server.serverVersion.isEmpty ? '' : ' (${server.serverVersion})';
  return '${server.name}$version - ${server.urlAuthority}';
}

class DoudouLanDiscovery {
  const DoudouLanDiscovery();

  Future<List<DoudouLanServer>> discover({
    Duration timeout = const Duration(seconds: 2),
    int port = doudouLanDiscoveryPort,
  }) async {
    final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    try {
      socket.broadcastEnabled = true;
      final request = utf8.encode(doudouLanDiscoveryRequest);
      socket.send(request, InternetAddress('255.255.255.255'), port);
      final found = <String, DoudouLanServer>{};
      final completer = Completer<void>();
      late final StreamSubscription<RawSocketEvent> sub;
      Timer? timer;
      sub = socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        final datagram = socket.receive();
        if (datagram == null) return;
        final server = parseDoudouLanResponse(
          datagram.data,
          datagram.address.address,
        );
        if (server != null) found['${server.host}:${server.port}'] = server;
      });
      timer = Timer(timeout, () {
        if (!completer.isCompleted) completer.complete();
      });
      await completer.future;
      timer.cancel();
      await sub.cancel();
      return found.values.toList();
    } finally {
      socket.close();
    }
  }
}
