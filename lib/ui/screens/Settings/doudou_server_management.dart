import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '/models/server.dart';
import '/services/backend/doudou_server_backend.dart';
import '/services/doudou_api/models.dart';
import '/ui/screens/Settings/settings_screen_controller.dart';
import '/utils/app_l10n.dart';

String sessionDisplayLabel(ApiSession session) {
  final device = session.deviceName?.isNotEmpty == true
      ? session.deviceName!
      : session.lastIp ?? 'unknown';
  return session.current ? '$device (current)' : device;
}

class DoudouServerManagementTile extends StatefulWidget {
  const DoudouServerManagementTile({super.key});

  @override
  State<DoudouServerManagementTile> createState() =>
      _DoudouServerManagementTileState();
}

class _DoudouServerManagementTileState
    extends State<DoudouServerManagementTile> {
  Future<ServerMeta>? _metaFuture;
  bool _busy = false;

  DoudouServerBackend? _backend() {
    final settings = Get.find<SettingsScreenController>();
    final server = settings.activeServer;
    if (server == null || server.type != ServerType.doudou) return null;
    final backend = settings.backendForServer(server);
    return backend is DoudouServerBackend ? backend : null;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final backend = _backend();
    if (backend != null && _metaFuture == null) {
      _metaFuture = backend.serverMeta();
    }
  }

  Future<void> _runAction(
    Future<void> Function() action,
    String confirmTitle,
    String successMessage,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(confirmTitle),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(dialogContext.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(dialogContext.l10n.confirm),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await action();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(successMessage)),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.operationFailed)),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final backend = _backend();
    if (backend == null) return const SizedBox.shrink();
    final future = _metaFuture ??= backend.serverMeta();
    return FutureBuilder<ServerMeta>(
      future: future,
      builder: (context, snapshot) {
        final meta = snapshot.data;
        if (meta == null) return const SizedBox.shrink();
        return Card(
          margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.devices_outlined),
                  title: Text(context.l10n.manageSessions),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => showDialog(
                    context: context,
                    builder: (_) => DoudouSessionsDialog(backend: backend),
                  ),
                ),
                if (meta.updateCapable)
                  ListTile(
                    leading: const Icon(Icons.system_update_alt_outlined),
                    title: Text(context.l10n.updateServer),
                    enabled: !_busy,
                    onTap: () => _runAction(
                      backend.runServerUpdate,
                      context.l10n.updateServer,
                      context.l10n.serverUpdateStarted,
                    ),
                  ),
                if (meta.rollbackAvailable)
                  ListTile(
                    leading: const Icon(Icons.undo_outlined),
                    title: Text(context.l10n.rollbackServer),
                    enabled: !_busy,
                    onTap: () => _runAction(
                      backend.runServerRollback,
                      context.l10n.rollbackServer,
                      context.l10n.serverRollbackStarted,
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class DoudouSessionsDialog extends StatefulWidget {
  const DoudouSessionsDialog({super.key, required this.backend});

  final DoudouServerBackend backend;

  @override
  State<DoudouSessionsDialog> createState() => _DoudouSessionsDialogState();
}

class _DoudouSessionsDialogState extends State<DoudouSessionsDialog> {
  List<ApiSession>? _sessions;

  @override
  void initState() {
    super.initState();
    _loadSessions();
  }

  Future<void> _loadSessions() async {
    final sessions = await widget.backend.sessions();
    if (!mounted) return;
    setState(() => _sessions = sessions);
  }

  Future<void> _revoke(ApiSession session) async {
    try {
      await widget.backend.revokeSession(session.id);
      if (!mounted) return;
      final sessions = await widget.backend.sessions();
      if (!mounted) return;
      setState(() => _sessions = sessions);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.operationFailed)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final sessions = _sessions;
    return AlertDialog(
      title: Text(context.l10n.manageSessions),
      content: SizedBox(
        width: 420,
        child: sessions == null
            ? const SizedBox(
                height: 96,
                child: Center(child: CircularProgressIndicator()),
              )
            : ListView.builder(
                shrinkWrap: true,
                itemCount: sessions.length,
                itemBuilder: (context, index) {
                  final session = sessions[index];
                  return ListTile(
                    dense: true,
                    title: Text(sessionDisplayLabel(session)),
                    subtitle: Text(
                        '${session.createdAt.toLocal()} - ${session.expiresAt.toLocal()}'),
                    trailing: session.current
                        ? null
                        : IconButton(
                            tooltip: context.l10n.revoke,
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () => _revoke(session),
                          ),
                  );
                },
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.done),
        ),
      ],
    );
  }
}
