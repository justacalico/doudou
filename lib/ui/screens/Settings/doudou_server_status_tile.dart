import 'package:flutter/material.dart';

import 'package:doudou/services/doudou_api/version_compatibility.dart';
import 'package:doudou/utils/app_l10n.dart';

class DoudouServerStatusTile extends StatelessWidget {
  const DoudouServerStatusTile({
    super.key,
    required this.compatibility,
    required this.securityWarnings,
    required this.updateAvailable,
    this.latestVersion,
  });

  final ServerCompatibility? compatibility;
  final List<String> securityWarnings;
  final bool updateAvailable;
  final String? latestVersion;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final messages = <String>[];
    String? title;

    switch (compatibility) {
      case ServerCompatibility.clientNewer:
        title = l10n.serverVersionMismatch;
        messages.add(l10n.serverVersionClientNewer);
      case ServerCompatibility.serverNewer:
        title = l10n.serverVersionMismatch;
        messages.add(l10n.serverVersionServerNewer);
      case ServerCompatibility.incompatible:
        title = l10n.serverVersionIncompatible;
      case ServerCompatibility.compatible:
      case null:
        break;
    }

    if (updateAvailable) {
      title ??= l10n.serverUpdateAvailable;
      final updateMessage = latestVersion?.isNotEmpty == true
          ? '${l10n.serverUpdateAvailable}: $latestVersion'
          : l10n.serverUpdateAvailable;
      messages.add(updateMessage);
    }

    for (final warning in securityWarnings) {
      if (warning == 'plain_http_public_url') {
        title ??= l10n.serverPlainHttpWarning;
        messages.add(l10n.serverPlainHttpWarning);
      } else {
        messages.add(warning);
      }
    }

    if (title == null && messages.isEmpty) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final isError = compatibility == ServerCompatibility.incompatible;
    final color =
        isError ? theme.colorScheme.error : theme.colorScheme.tertiary;
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: ListTile(
        leading: Icon(
          isError ? Icons.error_outline : Icons.warning_amber_outlined,
          color: color,
        ),
        title: Text(title ?? messages.first),
        subtitle: messages.isEmpty ? null : Text(messages.join('\n')),
      ),
    );
  }
}
