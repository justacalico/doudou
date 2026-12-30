import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '/services/doudou_auth_flow_service.dart';
import '/ui/design/doudou_tokens.dart';
import '/utils/app_l10n.dart';

class DoudouPasswordChangeOverlay extends StatelessWidget {
  const DoudouPasswordChangeOverlay({super.key});

  @override
  Widget build(BuildContext context) {
    if (!Get.isRegistered<DoudouAuthFlowService>()) {
      return const SizedBox.shrink();
    }
    final service = Get.find<DoudouAuthFlowService>();
    return SizedBox.expand(
      child: Obx(() {
        final request = service.pendingPasswordChange.value;
        if (request == null) return const SizedBox.shrink();
        return Material(
          color: Colors.black54,
          child: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(vertical: DoudouSpace.s20),
              child: Center(
                child: _PasswordChangePanel(
                  key: ValueKey(request.serverId),
                  service: service,
                  request: request,
                ),
              ),
            ),
          ),
        );
      }),
    );
  }
}

class _PasswordChangePanel extends StatefulWidget {
  const _PasswordChangePanel({
    super.key,
    required this.service,
    required this.request,
  });

  final DoudouAuthFlowService service;
  final DoudouPasswordChangeRequest request;

  @override
  State<_PasswordChangePanel> createState() => _PasswordChangePanelState();
}

class _PasswordChangePanelState extends State<_PasswordChangePanel> {
  final _newPasswordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _newPasswordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final l10n = context.l10n;
    final password = _newPasswordController.text;
    if (password.length < 10) {
      setState(() => _error = l10n.passwordTooShort);
      return;
    }
    if (password != _confirmPasswordController.text) {
      setState(() => _error = l10n.passwordsDoNotMatch);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.service.completePendingPasswordChange(password);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final availableWidth = MediaQuery.sizeOf(context).width - 32;
    final panelWidth = availableWidth < 390 ? availableWidth : 390.0;
    return SizedBox(
      width: panelWidth,
      child: Card(
        margin: const EdgeInsets.all(DoudouSpace.s20),
        child: Padding(
          padding: const EdgeInsets.all(DoudouSpace.s20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l10n.passwordChangeRequiredTitle,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: DoudouSpace.s8),
              Text(
                '${l10n.passwordChangeRequiredMessage} ${l10n.username}: ${widget.request.username}',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: DoudouSpace.s16),
              TextField(
                controller: _newPasswordController,
                autofocus: true,
                obscureText: true,
                enabled: !_busy,
                decoration: InputDecoration(labelText: l10n.newPassword),
                textInputAction: TextInputAction.next,
              ),
              const SizedBox(height: DoudouSpace.s12),
              TextField(
                controller: _confirmPasswordController,
                obscureText: true,
                enabled: !_busy,
                decoration: InputDecoration(labelText: l10n.confirmPassword),
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submit(),
              ),
              if (_error != null) ...[
                const SizedBox(height: DoudouSpace.s12),
                Text(
                  _error!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ],
              const SizedBox(height: DoudouSpace.s20),
              Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: DoudouSpace.s8,
                runSpacing: DoudouSpace.s8,
                children: [
                  TextButton(
                    onPressed: _busy
                        ? null
                        : widget.service.cancelPendingPasswordChange,
                    child: Text(l10n.cancel),
                  ),
                  FilledButton(
                    onPressed: _busy ? null : _submit,
                    child: _busy
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Text(l10n.changePassword),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
