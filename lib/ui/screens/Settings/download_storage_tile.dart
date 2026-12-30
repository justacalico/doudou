import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';

import '/models/server.dart';
import '/services/backend/doudou_server_backend.dart';
import '/services/download_storage.dart';
import '/services/downloader.dart';
import '/ui/screens/Settings/settings_screen_controller.dart';
import '/utils/app_l10n.dart';
import '/utils/server_storage.dart';

class DownloadStorageTile extends StatefulWidget {
  const DownloadStorageTile({super.key});

  @override
  State<DownloadStorageTile> createState() => _DownloadStorageTileState();
}

class _DownloadStorageTileState extends State<DownloadStorageTile> {
  Future<_DownloadStorageState>? _future;
  bool _busy = false;

  Future<_DownloadStorageState> _load() async {
    final settings = Get.find<SettingsScreenController>();
    final serverId = settings.activeServerId.value ?? 0;
    final box = await Hive.openBox(songDownloadsBoxName(serverId));
    final local = inspectDownloadStorage(box.values.whereType<Map>());
    int? serverRecords;
    int? serverBytes;
    final backend = settings.currentBackend;
    if (settings.activeServer?.type == ServerType.doudou &&
        backend is DoudouServerBackend) {
      try {
        final deviceId = await backend.currentDeviceId();
        final summary = await backend.downloadSummary(deviceId: deviceId);
        serverRecords = summary.totalRecords;
        serverBytes = summary.totalBytes;
      } catch (_) {}
    }
    return _DownloadStorageState(
      local: local,
      serverRecords: serverRecords,
      serverBytes: serverBytes,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _future ??= _load();
  }

  Future<void> _reconcile() async {
    setState(() => _busy = true);
    try {
      await Get.find<Downloader>().reconcileServerDownloads();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.operationFailed)),
      );
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _future = _load();
        });
      }
    }
  }

  Future<void> _cleanup() async {
    setState(() => _busy = true);
    try {
      await Get.find<Downloader>().cleanMissingDownloadRecords();
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _future = _load();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final future = _future ??= _load();
    return FutureBuilder<_DownloadStorageState>(
      future: future,
      builder: (context, snapshot) {
        final state = snapshot.data;
        final local = state?.local;
        final subtitle = <String>[
          if (local != null)
            '${local.presentRecords}/${local.totalRecords} · ${formatStorageBytes(local.presentBytes)}',
          if (state?.serverRecords != null)
            'server: ${state!.serverRecords} · ${formatStorageBytes(state.serverBytes ?? 0)}',
          context.l10n.downloadsArePerDevice,
        ].join('\n');
        return ListTile(
          leading: const Icon(Icons.storage_outlined),
          title: Text(context.l10n.downloadStorage),
          subtitle: Text(subtitle),
          isThreeLine: true,
          trailing: Wrap(
            spacing: 4,
            children: [
              TextButton(
                onPressed: _busy ? null : _cleanup,
                child: Text(context.l10n.cleanUp),
              ),
              TextButton(
                onPressed: _busy ? null : _reconcile,
                child: Text(context.l10n.reconcile),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _DownloadStorageState {
  const _DownloadStorageState({
    required this.local,
    this.serverRecords,
    this.serverBytes,
  });

  final DownloadStorageReport local;
  final int? serverRecords;
  final int? serverBytes;
}
