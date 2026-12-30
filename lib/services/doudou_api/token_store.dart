import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

abstract class DoudouTokenStore {
  Future<String?> read(String key);
  Future<void> write(String key, String token);
  Future<void> delete(String key);
}

class MemoryDoudouTokenStore implements DoudouTokenStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String token) async {
    values[key] = token;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}

class SecureDoudouTokenStore implements DoudouTokenStore {
  SecureDoudouTokenStore([this.storage = const FlutterSecureStorage()]);

  final FlutterSecureStorage storage;

  String _storageKey(String key) =>
      'doudou.server.${sha256.convert(utf8.encode(key)).toString()}';

  @override
  Future<String?> read(String key) => storage.read(key: _storageKey(key));

  @override
  Future<void> write(String key, String token) =>
      storage.write(key: _storageKey(key), value: token);

  @override
  Future<void> delete(String key) => storage.delete(key: _storageKey(key));
}
