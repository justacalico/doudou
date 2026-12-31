import 'dart:async';

import 'package:get/get.dart';

import 'doudou_api/doudou_api_client.dart';

class DoudouPasswordChangeRequest {
  DoudouPasswordChangeRequest({
    required this.serverId,
    required this.baseUrl,
    required this.username,
    required this.currentPassword,
    required this.token,
  });

  final int serverId;
  final String baseUrl;
  final String username;
  final String currentPassword;
  final String token;
}

typedef DoudouPasswordChangeClientFactory = DoudouApiClient Function(
  String baseUrl,
  String token,
);

class DoudouAuthFlowService extends GetxService {
  DoudouAuthFlowService({DoudouPasswordChangeClientFactory? clientFactory})
      : _clientFactory = clientFactory ?? _defaultClientFactory;

  final DoudouPasswordChangeClientFactory _clientFactory;
  final pendingPasswordChange = Rxn<DoudouPasswordChangeRequest>();
  final _completers = <int, Completer<String>>{};
  void Function(int serverId, String newPassword)? onPasswordChanged;

  static DoudouApiClient _defaultClientFactory(String baseUrl, String token) =>
      DoudouApiClient(baseUrl: baseUrl, token: token);

  Future<String> requirePasswordChange(DoudouPasswordChangeRequest request) {
    final existing = _completers[request.serverId];
    if (existing != null) return existing.future;
    final completer = Completer<String>();
    _completers[request.serverId] = completer;
    pendingPasswordChange.value = request;
    return completer.future;
  }

  Future<void> completePendingPasswordChange(String newPassword) async {
    final request = pendingPasswordChange.value;
    if (request == null) return;
    final client = _clientFactory(request.baseUrl, request.token);
    await client.changePassword(
      currentPassword: request.currentPassword,
      newPassword: newPassword,
    );
    onPasswordChanged?.call(request.serverId, newPassword);
    pendingPasswordChange.value = null;
    _completers.remove(request.serverId)?.complete(newPassword);
  }

  void cancelPendingPasswordChange() {
    final request = pendingPasswordChange.value;
    if (request == null) return;
    pendingPasswordChange.value = null;
    _completers.remove(request.serverId)?.completeError(
          DoudouApiException(
            message: 'Password change cancelled',
            code: 'password_change_cancelled',
          ),
        );
  }
}
