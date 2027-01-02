import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '/services/backend/doudou_server_backend.dart';
import '/services/doudou_api/models.dart';
import '/utils/app_l10n.dart';

class HmbImportPickerQuery {
  const HmbImportPickerQuery({required this.type, this.allowedExtensions});

  final FileType type;
  final List<String>? allowedExtensions;

  static HmbImportPickerQuery forPlatform({
    required bool isAndroid,
    required bool isIOS,
    required bool isMacOS,
  }) {
    if (isAndroid || isIOS || isMacOS) {
      return const HmbImportPickerQuery(type: FileType.any);
    }
    return const HmbImportPickerQuery(
      type: FileType.custom,
      allowedExtensions: ['hmb'],
    );
  }
}

bool isHmbBackupName(String name) {
  final dot = name.lastIndexOf('.');
  if (dot <= 0 || dot == name.length - 1) return false;
  return name.substring(dot + 1).toLowerCase() == 'hmb';
}

class DoudouServerAdminSection extends StatefulWidget {
  const DoudouServerAdminSection({super.key, required this.backend});

  final DoudouServerBackend backend;

  @override
  State<DoudouServerAdminSection> createState() =>
      _DoudouServerAdminSectionState();
}

class _DoudouServerAdminSectionState extends State<DoudouServerAdminSection> {
  Future<ApiUser>? _userFuture;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _userFuture ??= widget.backend.currentUser();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<ApiUser>(
      future: _userFuture,
      builder: (context, snapshot) {
        final user = snapshot.data;
        if (user == null) {
          return const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        return Column(
          children: [
            if (user.isAdmin)
              ListTile(
                leading: const Icon(Icons.manage_accounts_outlined),
                title: Text(context.l10n.manageAccounts),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => showDialog(
                  context: context,
                  builder: (_) => DoudouAccountsDialog(backend: widget.backend),
                ),
              ),
            ListTile(
              leading: const Icon(Icons.file_upload_outlined),
              title: Text(context.l10n.importHmbBackup),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _importBackup(context, isAdmin: user.isAdmin),
            ),
          ],
        );
      },
    );
  }

  Future<void> _importBackup(BuildContext context,
      {required bool isAdmin}) async {
    final query = HmbImportPickerQuery.forPlatform(
      isAndroid: GetPlatform.isAndroid,
      isIOS: GetPlatform.isIOS,
      isMacOS: GetPlatform.isMacOS,
    );
    final picked = await FilePicker.platform.pickFiles(
      dialogTitle: context.l10n.importHmbBackup,
      type: query.type,
      allowedExtensions: query.allowedExtensions,
      withData: true,
    );
    if (picked == null || picked.files.isEmpty || !context.mounted) return;
    final file = picked.files.first;
    if (!isHmbBackupName(file.name)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.hmbBackupRequired)),
      );
      return;
    }
    final bytes = file.bytes;
    if (bytes == null) return;

    String? targetUserId;
    if (isAdmin) {
      targetUserId = await showDialog<String>(
        context: context,
        builder: (_) => DoudouImportAccountDialog(backend: widget.backend),
      );
      if (targetUserId == null || !context.mounted) return;
    }

    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        content: Row(
          children: [
            const CircularProgressIndicator(),
            const SizedBox(width: 16),
            Text(l10n.importingHmbBackup),
          ],
        ),
      ),
    );
    try {
      final report =
          await widget.backend.importHmbBackup(bytes, userId: targetUserId);
      if (!context.mounted) return;
      Navigator.of(context).pop();
      showDialog(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(l10n.importHmbBackup),
          content: Text(l10n.hmbImportResult(
            report.imported,
            report.skipped,
            report.duplicates,
            report.failed,
          )),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(dialogContext.l10n.done),
            ),
          ],
        ),
      );
    } catch (_) {
      if (!context.mounted) return;
      Navigator.of(context).pop();
      messenger.showSnackBar(SnackBar(content: Text(l10n.operationFailed)));
    }
  }
}

class DoudouAccountsDialog extends StatefulWidget {
  const DoudouAccountsDialog({super.key, required this.backend});

  final DoudouServerBackend backend;

  @override
  State<DoudouAccountsDialog> createState() => _DoudouAccountsDialogState();
}

class _DoudouAccountsDialogState extends State<DoudouAccountsDialog> {
  List<ApiUser>? _users;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final users = await widget.backend.serverUsers();
      if (!mounted) return;
      setState(() => _users = users);
    } catch (_) {
      if (!mounted) return;
      setState(() => _users = const []);
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
      await _load();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.operationFailed)),
      );
    }
  }

  Future<void> _deleteUser(ApiUser user) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        content: Text(dialogContext.l10n.deleteAccountConfirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(dialogContext.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(dialogContext.l10n.delete),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _run(() => widget.backend.deleteServerUser(user.id));
  }

  Future<void> _editUser(ApiUser user) async {
    final result = await showDialog<_AccountEditResult>(
      context: context,
      builder: (_) => _AccountEditDialog(user: user),
    );
    if (result == null) return;
    await _run(() async {
      await widget.backend.updateServerUser(
        user.id,
        password: result.password?.isNotEmpty == true ? result.password : null,
        role: result.role,
      );
    });
  }

  Future<void> _createUser() async {
    final result = await showDialog<_AccountEditResult>(
      context: context,
      builder: (_) => const _AccountEditDialog(),
    );
    if (result == null) return;
    await _run(() async {
      await widget.backend.createServerUser(
        username: result.username ?? '',
        password: result.password ?? '',
        role: result.role ?? 'user',
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final users = _users;
    return AlertDialog(
      title: Text(context.l10n.manageAccounts),
      content: SizedBox(
        width: 460,
        child: users == null
            ? const SizedBox(
                height: 96,
                child: Center(child: CircularProgressIndicator()),
              )
            : ListView(
                shrinkWrap: true,
                children: [
                  for (final user in users)
                    ListTile(
                      dense: true,
                      title: Text(user.username),
                      subtitle: Text([
                        user.isAdmin
                            ? context.l10n.admin
                            : context.l10n.userRole,
                        if (user.disabled) context.l10n.disabled,
                      ].join(' - ')),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: context.l10n.edit,
                            icon: const Icon(Icons.edit_outlined),
                            onPressed: () => _editUser(user),
                          ),
                          IconButton(
                            tooltip: user.disabled
                                ? context.l10n.enabled
                                : context.l10n.disabled,
                            icon: Icon(user.disabled
                                ? Icons.toggle_off_outlined
                                : Icons.toggle_on_outlined),
                            onPressed: () => _run(() => widget.backend
                                .updateServerUser(user.id,
                                    disabled: !user.disabled)),
                          ),
                          IconButton(
                            tooltip: context.l10n.delete,
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () => _deleteUser(user),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
      ),
      actions: [
        TextButton(
          onPressed: _createUser,
          child: Text(context.l10n.createAccount),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.close),
        ),
      ],
    );
  }
}

class _AccountEditResult {
  _AccountEditResult({this.username, this.password, this.role});

  final String? username;
  final String? password;
  final String? role;
}

class _AccountEditDialog extends StatefulWidget {
  const _AccountEditDialog({this.user});

  final ApiUser? user;

  @override
  State<_AccountEditDialog> createState() => _AccountEditDialogState();
}

class _AccountEditDialogState extends State<_AccountEditDialog> {
  late final TextEditingController _username =
      TextEditingController(text: widget.user?.username ?? '');
  final TextEditingController _password = TextEditingController();
  late String _role = widget.user?.role ?? 'user';

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final creating = widget.user == null;
    return AlertDialog(
      title: Text(creating ? context.l10n.createAccount : context.l10n.edit),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (creating)
              TextField(
                controller: _username,
                decoration: InputDecoration(labelText: context.l10n.username),
              ),
            TextField(
              controller: _password,
              obscureText: true,
              decoration: InputDecoration(
                labelText: creating
                    ? context.l10n.password
                    : context.l10n.newPasswordOptional,
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _role,
              decoration: InputDecoration(labelText: context.l10n.role),
              items: [
                DropdownMenuItem(
                    value: 'user', child: Text(context.l10n.userRole)),
                DropdownMenuItem(
                    value: 'admin', child: Text(context.l10n.admin)),
              ],
              onChanged: (value) {
                if (value != null) setState(() => _role = value);
              },
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_AccountEditResult(
            username: _username.text.trim(),
            password: _password.text,
            role: _role,
          )),
          child: Text(creating ? context.l10n.create : context.l10n.save),
        ),
      ],
    );
  }
}

class DoudouImportAccountDialog extends StatefulWidget {
  const DoudouImportAccountDialog({super.key, required this.backend});

  final DoudouServerBackend backend;

  @override
  State<DoudouImportAccountDialog> createState() =>
      _DoudouImportAccountDialogState();
}

class _DoudouImportAccountDialogState extends State<DoudouImportAccountDialog> {
  List<ApiUser>? _users;
  String? _selected;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final users = await widget.backend.serverUsers();
      if (!mounted) return;
      setState(() {
        _users = users;
        _selected = users.isEmpty ? null : users.first.id;
      });
    } catch (_) {
      if (!mounted) return;
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final users = _users;
    return AlertDialog(
      title: Text(context.l10n.importAccountPrompt),
      content: SizedBox(
        width: 360,
        child: users == null
            ? const SizedBox(
                height: 96,
                child: Center(child: CircularProgressIndicator()),
              )
            : DropdownButtonFormField<String>(
                initialValue: _selected,
                items: [
                  for (final user in users)
                    DropdownMenuItem(
                        value: user.id, child: Text(user.username)),
                ],
                onChanged: (value) => setState(() => _selected = value),
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.cancel),
        ),
        FilledButton(
          onPressed: _selected == null
              ? null
              : () => Navigator.of(context).pop(_selected),
          child: Text(context.l10n.importHmb),
        ),
      ],
    );
  }
}
