import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';

import '../autofill/autofill_settings.dart';
import '../controller/vault_controller.dart';
import '../model/vault_entry.dart';
import '../storage/session_settings_store.dart';
import '../sync/sync_controller.dart';
import 'credential_editor.dart';
import 'backup_screen.dart';
import 'sync_dialog.dart';

class VaultHome extends StatefulWidget {
  const VaultHome({
    super.key,
    required this.controller,
    required this.syncController,
  });

  final VaultController controller;
  final SyncController syncController;

  @override
  State<VaultHome> createState() => _VaultHomeState();
}

class _VaultHomeState extends State<VaultHome> {
  final _search = TextEditingController();
  final _sessionSettings = SessionSettingsStore();

  Future<void> _openIdleTimeout() => showDialog<void>(
    context: context,
    builder: (_) => _IdleTimeoutDialog(
      controller: widget.controller,
      store: _sessionSettings,
    ),
  );

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<VaultEntry> get _visibleEntries {
    final query = _search.text.trim().toLowerCase();
    final entries = widget.controller.entries.where((entry) {
      if (query.isEmpty) return true;
      return entry.title.toLowerCase().contains(query) ||
          entry.username.toLowerCase().contains(query) ||
          entry.url.toLowerCase().contains(query);
    }).toList();
    entries.sort((a, b) {
      if (a.isFavorite != b.isFavorite) return a.isFavorite ? -1 : 1;
      return a.title.toLowerCase().compareTo(b.title.toLowerCase());
    });
    return entries;
  }

  Future<void> _edit([VaultEntry? entry]) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) =>
          CredentialEditorDialog(controller: widget.controller, entry: entry),
    );
  }

  Future<void> _openSync() {
    return showDialog<void>(
      context: context,
      barrierDismissible: !widget.syncController.isBusy,
      builder: (_) => SyncDialog(controller: widget.syncController),
    );
  }

  Future<void> _openQuickUnlock() {
    return showDialog<void>(
      context: context,
      barrierDismissible: !widget.controller.quickUnlockBusy,
      builder: (_) => _QuickUnlockDialog(controller: widget.controller),
    );
  }

  Future<void> _openBackup() => Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => BackupScreen(controller: widget.controller),
    ),
  );

  Future<void> _syncNow() async {
    final success = await widget.syncController.synchronize();
    if (!mounted) return;
    final message = widget.syncController.message;
    if (message == null) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: success
              ? null
              : Theme.of(context).colorScheme.errorContainer,
        ),
      );
  }

  Future<void> _delete(VaultEntry entry) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Excluir credencial?'),
        content: Text(
          '“${entry.title}” será removida deste dispositivo. Esta ação não pode ser desfeita.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );
    if (confirmed == true) await widget.controller.deleteEntry(entry);
  }

  Future<void> _copy(String value, {required bool sensitive}) async {
    final copied = await widget.controller.copyToClipboard(
      value,
      sensitive: sensitive,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            !copied
                ? 'Não foi possível copiar. Desbloqueie o cofre e tente novamente.'
                : sensitive
                ? 'Senha copiada. Ela será removida em 30 segundos.'
                : 'Usuário copiado.',
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final entries = _visibleEntries;
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 72,
        titleSpacing: 22,
        title: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: colors.primary,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                Icons.shield_outlined,
                color: colors.onPrimary,
                size: 22,
              ),
            ),
            if (MediaQuery.sizeOf(context).width >= 500) ...[
              const SizedBox(width: 12),
              const Text('VaultSync'),
            ],
          ],
        ),
        actions: [
          AnimatedBuilder(
            animation: widget.syncController,
            builder: (context, _) {
              final configured = widget.syncController.isConfigured;
              final connected = widget.syncController.isSignedIn;
              final busy = widget.syncController.isBusy;
              final syncState = widget.syncController.syncState;
              final syncIcon = switch (syncState) {
                VaultSyncState.idle => Icons.sync_rounded,
                VaultSyncState.scheduled => Icons.schedule_rounded,
                VaultSyncState.syncing => Icons.sync_rounded,
                VaultSyncState.upToDate => Icons.cloud_done_outlined,
                VaultSyncState.offline => Icons.cloud_off_outlined,
                VaultSyncState.error => Icons.sync_problem_rounded,
              };
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: connected
                    ? InputChip(
                        onPressed: busy
                            ? null
                            : widget.syncController.accountBindingReady
                            ? _syncNow
                            : _openSync,
                        onDeleted: busy ? null : _openSync,
                        avatar: syncState == VaultSyncState.syncing
                            ? const SizedBox.square(
                                dimension: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : Icon(syncIcon, size: 17),
                        label: Text(widget.syncController.statusLabel),
                        deleteIcon: const Icon(
                          Icons.manage_accounts_outlined,
                          size: 17,
                        ),
                        deleteButtonTooltipMessage: 'Conta e opções',
                        tooltip: widget.syncController.statusTooltip,
                      )
                    : ActionChip(
                        onPressed: _openSync,
                        avatar: Icon(
                          configured
                              ? Icons.cloud_outlined
                              : Icons.cloud_off_outlined,
                          size: 17,
                        ),
                        label: Text(
                          configured ? 'Conectar sync' : 'Sync desativado',
                        ),
                        tooltip: 'Conta e sincronização',
                      ),
              );
            },
          ),
          const SizedBox(width: 8),
          if (widget.controller.quickUnlockSupported)
            AnimatedBuilder(
              animation: widget.controller,
              builder: (context, _) => IconButton(
                onPressed: widget.controller.isBusy ? null : _openQuickUnlock,
                icon: Icon(
                  widget.controller.quickUnlockEnabled
                      ? Icons.fingerprint_rounded
                      : Icons.fingerprint_outlined,
                ),
                tooltip: widget.controller.quickUnlockEnabled
                    ? '${widget.controller.quickUnlockName} ativado'
                    : 'Ativar ${widget.controller.quickUnlockName}',
              ),
            ),
          AnimatedBuilder(
            animation: widget.controller,
            builder: (context, _) => IconButton(
              onPressed: _openIdleTimeout,
              icon: Icon(
                widget.controller.idleTimeout == Duration.zero
                    ? Icons.timer_off_outlined
                    : Icons.timer_outlined,
              ),
              tooltip: widget.controller.idleTimeout == Duration.zero
                  ? 'Bloqueio automático desligado'
                  : 'Bloqueia após ${widget.controller.idleTimeout.inMinutes} min ocioso',
            ),
          ),
          IconButton(
            onPressed: widget.controller.lock,
            icon: const Icon(Icons.lock_outline_rounded),
            tooltip: 'Bloquear cofre',
          ),
          const SizedBox(width: 12),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1040),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final header = Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Seu cofre',
                            style: Theme.of(context).textTheme.headlineSmall,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${widget.controller.entries.length} ${widget.controller.entries.length == 1 ? 'credencial protegida' : 'credenciais protegidas'}',
                            style: TextStyle(color: colors.onSurfaceVariant),
                          ),
                          const SizedBox(height: 6),
                          TextButton.icon(
                            onPressed: widget.controller.isBusy
                                ? null
                                : _openBackup,
                            icon: const Icon(Icons.backup_outlined),
                            label: const Text('Backup e restauração'),
                          ),
                          if (!kIsWeb &&
                              defaultTargetPlatform == TargetPlatform.android)
                            TextButton.icon(
                              onPressed: () => Navigator.of(context).push<void>(
                                MaterialPageRoute(
                                  builder: (_) => const AutofillSettingsPage(),
                                ),
                              ),
                              icon: const Icon(Icons.password_rounded),
                              label: const Text('Preenchimento automático'),
                            ),
                        ],
                      );
                      final search = SizedBox(
                        width: 360,
                        child: TextField(
                          controller: _search,
                          onChanged: (_) => setState(() {}),
                          decoration: InputDecoration(
                            hintText: 'Buscar no cofre',
                            prefixIcon: const Icon(Icons.search_rounded),
                            suffixIcon: _search.text.isEmpty
                                ? null
                                : IconButton(
                                    onPressed: () {
                                      _search.clear();
                                      setState(() {});
                                    },
                                    icon: const Icon(Icons.close_rounded),
                                    tooltip: 'Limpar busca',
                                  ),
                          ),
                        ),
                      );
                      if (constraints.maxWidth < 680) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            header,
                            const SizedBox(height: 18),
                            search,
                          ],
                        );
                      }
                      return Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [header, search],
                      );
                    },
                  ),
                  if (widget.controller.errorMessage != null) ...[
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: colors.errorContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        widget.controller.errorMessage!,
                        style: TextStyle(color: colors.onErrorContainer),
                      ),
                    ),
                  ],
                  const SizedBox(height: 22),
                  if (widget.controller.isBusy)
                    const LinearProgressIndicator(minHeight: 2),
                  Expanded(
                    child: entries.isEmpty
                        ? _EmptyVault(
                            hasSearch: _search.text.isNotEmpty,
                            onAdd: _edit,
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.only(top: 4, bottom: 84),
                            itemCount: entries.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 10),
                            itemBuilder: (context, index) => _CredentialCard(
                              entry: entries[index],
                              onCopyUsername: () => _copy(
                                entries[index].username,
                                sensitive: false,
                              ),
                              onCopyPassword: () => _copy(
                                entries[index].password,
                                sensitive: true,
                              ),
                              onFavorite: () => widget.controller
                                  .toggleFavorite(entries[index]),
                              onEdit: () => _edit(entries[index]),
                              onDelete: () => _delete(entries[index]),
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: widget.controller.isBusy ? null : _edit,
        icon: const Icon(Icons.add_rounded),
        label: const Text('Nova credencial'),
      ),
    );
  }
}

class _QuickUnlockDialog extends StatelessWidget {
  const _QuickUnlockDialog({required this.controller});

  final VaultController controller;

  Future<void> _change(BuildContext context) async {
    final success = controller.quickUnlockEnabled
        ? await controller.disableQuickUnlock()
        : await controller.enableQuickUnlock();
    if (!context.mounted) return;
    if (success) {
      final messenger = ScaffoldMessenger.of(context);
      Navigator.of(context).pop();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            controller.quickUnlockEnabled
                ? '${controller.quickUnlockName} ativado neste dispositivo.'
                : 'Desbloqueio rápido desativado neste dispositivo.',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) => AlertDialog(
        icon: const Icon(Icons.fingerprint_rounded, size: 38),
        title: Text(
          controller.quickUnlockEnabled
              ? '${controller.quickUnlockName} está ativado'
              : 'Ativar ${controller.quickUnlockName}?',
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                controller.quickUnlockEnabled
                    ? 'Você pode abrir o cofre neste dispositivo sem digitar '
                          'a senha-mestra.'
                    : 'Depois de ativar, a autenticação deste dispositivo '
                          'poderá abrir o cofre sem digitar a senha-mestra.',
              ),
              const SizedBox(height: 14),
              const Text(
                'A senha-mestra não é salva. Somente a chave criptográfica do '
                'cofre é protegida pelo sistema deste dispositivo. Qualquer '
                'pessoa autorizada no aparelho poderá usá-la.',
              ),
              if (controller.errorMessage != null) ...[
                const SizedBox(height: 14),
                Text(
                  controller.errorMessage!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: controller.quickUnlockBusy
                ? null
                : () => Navigator.of(context).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton.icon(
            onPressed: controller.quickUnlockBusy
                ? null
                : () => _change(context),
            icon: controller.quickUnlockBusy
                ? const SizedBox.square(
                    dimension: 17,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(
                    controller.quickUnlockEnabled
                        ? Icons.no_encryption_outlined
                        : Icons.fingerprint_rounded,
                  ),
            label: Text(controller.quickUnlockEnabled ? 'Desativar' : 'Ativar'),
          ),
        ],
      ),
    );
  }
}

class _CredentialCard extends StatelessWidget {
  const _CredentialCard({
    required this.entry,
    required this.onCopyUsername,
    required this.onCopyPassword,
    required this.onFavorite,
    required this.onEdit,
    required this.onDelete,
  });

  final VaultEntry entry;
  final VoidCallback onCopyUsername;
  final VoidCallback onCopyPassword;
  final VoidCallback onFavorite;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final initial = entry.title.trim().isEmpty
        ? '?'
        : entry.title.trim()[0].toUpperCase();
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onEdit,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              CircleAvatar(
                radius: 23,
                backgroundColor: colors.primaryContainer,
                foregroundColor: colors.onPrimaryContainer,
                child: Text(
                  initial,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            entry.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        if (entry.isFavorite) ...[
                          const SizedBox(width: 7),
                          Icon(
                            Icons.star_rounded,
                            color: colors.tertiary,
                            size: 18,
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      entry.username.isNotEmpty
                          ? entry.username
                          : (entry.url.isNotEmpty ? entry.url : 'Sem usuário'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: colors.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              if (entry.username.isNotEmpty)
                IconButton(
                  onPressed: onCopyUsername,
                  icon: const Icon(Icons.person_outline),
                  tooltip: 'Copiar usuário',
                ),
              IconButton(
                onPressed: onCopyPassword,
                icon: const Icon(Icons.key_rounded),
                tooltip: 'Copiar senha',
              ),
              PopupMenuButton<String>(
                tooltip: 'Mais ações',
                onSelected: (value) {
                  switch (value) {
                    case 'favorite':
                      onFavorite();
                    case 'edit':
                      onEdit();
                    case 'delete':
                      onDelete();
                  }
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 'favorite',
                    child: ListTile(
                      dense: true,
                      leading: Icon(
                        entry.isFavorite
                            ? Icons.star_outline
                            : Icons.star_rounded,
                      ),
                      title: Text(
                        entry.isFavorite
                            ? 'Remover dos favoritos'
                            : 'Favoritar',
                      ),
                    ),
                  ),
                  const PopupMenuItem(
                    value: 'edit',
                    child: ListTile(
                      dense: true,
                      leading: Icon(Icons.edit_outlined),
                      title: Text('Editar'),
                    ),
                  ),
                  const PopupMenuItem(
                    value: 'delete',
                    child: ListTile(
                      dense: true,
                      leading: Icon(Icons.delete_outline),
                      title: Text('Excluir'),
                    ),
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

class _EmptyVault extends StatelessWidget {
  const _EmptyVault({required this.hasSearch, required this.onAdd});

  final bool hasSearch;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              hasSearch ? Icons.search_off_rounded : Icons.key_off_outlined,
              size: 54,
              color: colors.onSurfaceVariant,
            ),
            const SizedBox(height: 18),
            Text(
              hasSearch ? 'Nenhum resultado' : 'Seu cofre está vazio',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(
              hasSearch
                  ? 'Tente buscar por outro nome, usuário ou site.'
                  : 'Adicione sua primeira credencial para começar.',
              textAlign: TextAlign.center,
              style: TextStyle(color: colors.onSurfaceVariant),
            ),
            if (!hasSearch) ...[
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: onAdd,
                icon: const Icon(Icons.add_rounded),
                label: const Text('Adicionar credencial'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _IdleTimeoutDialog extends StatelessWidget {
  const _IdleTimeoutDialog({required this.controller, required this.store});

  final VaultController controller;
  final SessionSettingsStore store;

  static String _label(int minutes) => switch (minutes) {
    0 => 'Nunca — só bloqueio manual',
    1 => '1 minuto',
    60 => '1 hora',
    _ => '$minutes minutos',
  };

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Bloqueio automático'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'O cofre tranca sozinho depois deste tempo sem uso, e também ao '
            'minimizar a janela. Enquanto estiver destravado, os sites com '
            'endereço cadastrado preenchem sem abrir janela.',
          ),
          const SizedBox(height: 8),
          const Text(
            'Escolhendo “Nunca”, minimizar também deixa de trancar: a senha-'
            'mestra é pedida uma vez e vale até você trancar ou fechar o app.',
          ),
          const SizedBox(height: 12),
          AnimatedBuilder(
            animation: controller,
            builder: (context, _) => RadioGroup<int>(
              groupValue: controller.idleTimeout.inMinutes,
              onChanged: (value) {
                if (value == null) return;
                final chosen = Duration(minutes: value);
                controller.configureIdleTimeout(chosen);
                store.save(chosen);
              },
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final minutes in SessionSettingsStore.allowedMinutes)
                    RadioListTile<int>(
                      contentPadding: EdgeInsets.zero,
                      value: minutes,
                      title: Text(_label(minutes)),
                      subtitle: minutes == 0
                          ? const Text(
                              'A chave fica na memória até você trancar. '
                              'Qualquer pessoa com acesso à máquina destravada '
                              'preenche suas senhas.',
                            )
                          : null,
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Fechar'),
        ),
      ],
    );
  }
}
