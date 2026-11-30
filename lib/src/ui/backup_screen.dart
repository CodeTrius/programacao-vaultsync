import 'package:flutter/material.dart';

import '../backup/backup_file_access.dart';
import '../backup/vault_backup.dart';
import '../controller/vault_controller.dart';

class BackupScreen extends StatefulWidget {
  const BackupScreen({super.key, required this.controller, this.fileAccess});
  final VaultController controller;
  final BackupFileAccess? fileAccess;

  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen>
    with WidgetsBindingObserver {
  late final BackupFileAccess _files =
      widget.fileAccess ?? NativeBackupFileAccess();
  final _backupPassword = TextEditingController();
  final _currentPassword = TextEditingController();
  SelectedBackup? _selected;
  bool _fileBusy = false;
  String? _message;

  VaultController get _controller => widget.controller;
  bool get _busy => _fileBusy || _controller.isBusy;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _controller.addListener(_onVaultChanged);
  }

  void _onVaultChanged() {
    if (_controller.status == VaultStatus.locked) {
      _backupPassword.clear();
      _currentPassword.clear();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _backupPassword.clear();
      _currentPassword.clear();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.removeListener(_onVaultChanged);
    _controller.discardBackupPreview(notify: false);
    _backupPassword.dispose();
    _currentPassword.dispose();
    super.dispose();
  }

  Future<void> _export() async {
    if (_busy) return;
    setState(() {
      _fileBusy = true;
      _message = null;
    });
    try {
      final bytes = await _controller.exportEncryptedBackup();
      if (bytes == null || !mounted) return;
      final saved = await _files.save(bytes);
      if (mounted) {
        setState(
          () => _message = saved
              ? 'Backup criptografado salvo. Guarde o arquivo e sua senha-mestra em locais seguros e separados.'
              : 'Exportação cancelada. Nenhum backup foi salvo.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _message = 'Não foi possível salvar o backup. Escolha outro local e tente novamente.',
        );
      }
    } finally {
      if (mounted) setState(() => _fileBusy = false);
    }
  }

  Future<void> _pick() async {
    if (_busy) return;
    _controller.discardBackupPreview();
    _backupPassword.clear();
    setState(() {
      _fileBusy = true;
      _message = null;
      _selected = null;
    });
    try {
      final selected = await _files.pick();
      if (mounted) setState(() => _selected = selected);
    } on VaultBackupException catch (error) {
      if (mounted) setState(() => _message = error.message);
    } catch (_) {
      if (mounted) {
        setState(
          () => _message = 'Não foi possível ler o arquivo selecionado.',
        );
      }
    } finally {
      if (mounted) setState(() => _fileBusy = false);
    }
  }

  Future<void> _validate() async {
    final selected = _selected;
    if (_busy || selected == null) return;
    setState(() => _message = null);
    await _controller.prepareBackupRestore(
      selected.bytes,
      _backupPassword.text,
    );
    if (mounted) _backupPassword.clear();
  }

  Future<void> _confirm() async {
    final preview = _controller.backupPreview;
    if (_busy || preview == null) return;
    final success = await _controller.restorePreparedBackup();
    if (!mounted || !success) return;
    setState(() {
      _selected = null;
      _message =
          '${preview.addedCount} credenciais restauradas. '
          '${preview.skippedCount} itens idênticos foram ignorados. '
          'Nenhuma credencial atual foi substituída.';
    });
  }

  Future<void> _unlock() async {
    if (_busy) return;
    await _controller.unlock(_currentPassword.text);
    if (mounted) _currentPassword.clear();
  }

  Widget _passwordField(
    TextEditingController editor,
    String label,
    VoidCallback submit,
  ) => TextField(
    controller: editor,
    obscureText: true,
    enabled: !_busy,
    autocorrect: false,
    enableSuggestions: false,
    onSubmitted: (_) => submit(),
    decoration: InputDecoration(
      labelText: label,
      prefixIcon: const Icon(Icons.key_rounded),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final preview = _controller.backupPreview;
        final locked = _controller.status == VaultStatus.locked;
        final firstAccess = _controller.status == VaultStatus.needsSetup;
        final canValidate = _controller.isUnlocked || firstAccess;
        return PopScope(
          canPop: !_busy,
          child: Scaffold(
            appBar: AppBar(title: const Text('Backup e restauração')),
            body: SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                          'O backup contém somente o cofre criptografado. '
                          'Você precisará da senha-mestra usada na data da exportação para restaurá-lo. '
                          'Ele não recupera uma senha-mestra esquecida.',
                        ),
                        if (_busy) ...[
                          const SizedBox(height: 16),
                          const LinearProgressIndicator(),
                        ],
                        if (_message != null) ...[
                          const SizedBox(height: 16),
                          Text(_message!, key: const Key('backup_message')),
                        ],
                        if (_controller.errorMessage != null) ...[
                          const SizedBox(height: 12),
                          Text(
                            _controller.errorMessage!,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ],
                        const SizedBox(height: 24),
                        Text(
                          'Exportar',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'Escolha onde guardar uma cópia independente da sincronização.',
                        ),
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          onPressed: _busy || !_controller.isUnlocked
                              ? null
                              : _export,
                          icon: const Icon(Icons.save_alt_rounded),
                          label: const Text('Exportar backup criptografado'),
                        ),
                        const SizedBox(height: 24),
                        Text(
                          'Restaurar',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          firstAccess
                              ? 'O novo cofre usará a senha-mestra do backup. Confira a prévia antes de confirmar.'
                              : 'A restauração adiciona credenciais sem apagar ou substituir as atuais. '
                                    'Itens idênticos são ignorados; versões diferentes ficam como entradas separadas.',
                        ),
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          onPressed: _busy ? null : _pick,
                          icon: const Icon(Icons.folder_open_rounded),
                          label: const Text('Escolher arquivo de backup'),
                        ),
                        if (_selected != null) ...[
                          const SizedBox(height: 8),
                          Text(
                            'Arquivo: ${_selected!.name}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                        if (locked) ...[
                          const SizedBox(height: 24),
                          const Text(
                            'O cofre está bloqueado. Desbloqueie-o para exportar ou validar o backup. '
                            'O arquivo já selecionado será mantido.',
                          ),
                          const SizedBox(height: 12),
                          _passwordField(
                            _currentPassword,
                            'Senha-mestra do cofre atual',
                            _unlock,
                          ),
                          const SizedBox(height: 12),
                          FilledButton(
                            onPressed: _busy ? null : _unlock,
                            child: const Text('Desbloquear cofre atual'),
                          ),
                          if (_controller.quickUnlockEnabled &&
                              _controller.quickUnlockSupported)
                            TextButton.icon(
                              onPressed: _busy
                                  ? null
                                  : _controller.unlockQuickly,
                              icon: const Icon(Icons.fingerprint_rounded),
                              label: Text(
                                'Usar ${_controller.quickUnlockName}',
                              ),
                            ),
                        ],
                        if (canValidate &&
                            _selected != null &&
                            preview == null) ...[
                          const SizedBox(height: 20),
                          _passwordField(
                            _backupPassword,
                            'Senha-mestra do backup',
                            _validate,
                          ),
                          const SizedBox(height: 12),
                          FilledButton(
                            onPressed: _busy ? null : _validate,
                            child: const Text('Validar e ver prévia'),
                          ),
                        ],
                        if (preview != null) ...[
                          const SizedBox(height: 24),
                          Text(
                            'Prévia da restauração',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            '${preview.totalCount} itens no backup · ${preview.addedCount} a adicionar · '
                            '${preview.skippedCount} idênticos ignorados.',
                          ),
                          Text(
                            'Última alteração da cópia: ${preview.snapshotAt.toLocal()}',
                          ),
                          const SizedBox(height: 12),
                          for (final entry in preview.entries.take(50))
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(Icons.key_outlined),
                              title: Text(
                                entry.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                entry.username,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          if (preview.addedCount > 50)
                            const Text('Exibindo os primeiros 50 itens.'),
                          const SizedBox(height: 12),
                          const Text(
                            'Ao confirmar, as novas credenciais serão sincronizadas se a conta estiver conectada. '
                            'A senha e as credenciais do cofre atual não serão substituídas.',
                          ),
                          const SizedBox(height: 12),
                          FilledButton.icon(
                            onPressed: _busy ? null : _confirm,
                            icon: const Icon(Icons.restore_rounded),
                            label: Text(
                              preview.createsVault
                                  ? 'Confirmar e restaurar cofre'
                                  : 'Confirmar restauração',
                            ),
                          ),
                          TextButton(
                            onPressed: _busy
                                ? null
                                : _controller.discardBackupPreview,
                            child: const Text('Cancelar prévia — não importar'),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
