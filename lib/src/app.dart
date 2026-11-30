import 'dart:async';

import 'package:flutter/material.dart';

import 'controller/vault_controller.dart';
import 'session/browser_session_host.dart';
import 'session/browser_session_service.dart';
import 'storage/session_settings_store.dart';
import 'storage/vault_repository.dart';
import 'sync/supabase_config.dart';
import 'sync/sync_controller.dart';
import 'ui/vault_gate.dart';

class VaultSyncApp extends StatefulWidget {
  const VaultSyncApp({super.key});

  @override
  State<VaultSyncApp> createState() => _VaultSyncAppState();
}

class _VaultSyncAppState extends State<VaultSyncApp>
    with WidgetsBindingObserver {
  late final VaultController _controller;
  late final SyncController _syncController;
  late final BrowserSessionService _browserSession;
  late final BrowserSessionHost _browserSessionHost;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final repository = VaultRepository();
    _controller = VaultController(repository)..initialize();
    _syncController = SyncController(
      repository: repository,
      vaultController: _controller,
      client: SupabaseConfig.client,
      configurationError: SupabaseConfig.initializationError,
    );
    // Enquanto esta janela existir e o cofre estiver destravado, os
    // preenchimentos já aprovados são atendidos sem abrir outra janela.
    _browserSession = BrowserSessionService(_controller);
    _browserSessionHost = BrowserSessionHost(_browserSession)..start();
    _browserSession.addListener(_pendingSaveChanged);
    unawaited(_restoreIdleTimeout());
  }

  final _navigator = GlobalKey<NavigatorState>();
  bool _askingToSave = false;

  /// Um salvamento pedido pelo navegador só vira gravação depois que o usuário
  /// vê a origem e a conta aqui, na janela onde o cofre é controlado.
  void _pendingSaveChanged() {
    final pending = _browserSession.pendingSave;
    if (pending == null || _askingToSave) return;
    final context = _navigator.currentContext;
    if (context == null) return;
    _askingToSave = true;
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _PendingSaveDialog(session: _browserSession),
      ).whenComplete(() {
        _askingToSave = false;
        // Fechar sem decidir descarta: deixar pendente bloquearia o próximo.
        _browserSession.discardSave();
      }),
    );
  }

  Future<void> _restoreIdleTimeout() async {
    final saved = await SessionSettingsStore().load();
    // Sem preferência gravada vale o padrão já definido no controlador.
    if (saved != null && mounted) _controller.configureIdleTimeout(saved);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _controller.retryClipboardClear();
    // O processo está encerrando: trancar aqui é higiene, não política.
    if (state == AppLifecycleState.detached) {
      _controller.lock(clearClipboard: false);
      return;
    }
    // Minimizar dispara `hidden` no Windows.
    if (!_controller.locksWhenHidden) return;
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      // Preserva o prazo de cópia para permitir colar em outro aplicativo.
      _controller.lock(clearClipboard: false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _browserSession.removeListener(_pendingSaveChanged);
    _browserSessionHost.stop();
    _browserSession.dispose();
    _syncController.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF42D7B6);
    final colors = ColorScheme.fromSeed(
      seedColor: seed,
      brightness: Brightness.dark,
      surface: const Color(0xFF111917),
    );

    return MaterialApp(
      navigatorKey: _navigator,
      debugShowCheckedModeBanner: false,
      title: 'VaultSync',
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: colors,
        scaffoldBackgroundColor: const Color(0xFF09110F),
        cardTheme: CardThemeData(
          color: const Color(0xFF131E1B),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(
              color: colors.outlineVariant.withValues(alpha: .45),
            ),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: const Color(0xFF101A17),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide(
              color: colors.outlineVariant.withValues(alpha: .55),
            ),
          ),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 16,
          ),
        ),
        snackBarTheme: SnackBarThemeData(
          behavior: SnackBarBehavior.floating,
          backgroundColor: colors.inverseSurface,
          contentTextStyle: TextStyle(color: colors.onInverseSurface),
        ),
      ),
      home: VaultGate(controller: _controller, syncController: _syncController),
    );
  }
}

class _PendingSaveDialog extends StatefulWidget {
  const _PendingSaveDialog({required this.session});

  final BrowserSessionService session;

  @override
  State<_PendingSaveDialog> createState() => _PendingSaveDialogState();
}

class _PendingSaveDialogState extends State<_PendingSaveDialog> {
  bool _saving = false;

  Future<void> _save() async {
    setState(() => _saving = true);
    final ok = await widget.session.confirmSave();
    if (!mounted) return;
    Navigator.of(context).pop();
    if (!ok) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final pending = widget.session.pendingSave;
    // O cofre pode ter trancado enquanto o diálogo estava aberto.
    if (pending == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).pop();
      });
      return const SizedBox.shrink();
    }
    return AlertDialog(
      title: Text(
        pending.isUpdate ? 'Atualizar a senha guardada?' : 'Salvar este login?',
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Site:'),
          Text(pending.origin, textDirection: TextDirection.ltr),
          const SizedBox(height: 12),
          const Text('Conta:'),
          Text(pending.username, textDirection: TextDirection.ltr),
          if (pending.isUpdate) ...[
            const SizedBox(height: 12),
            const Text(
              'Já existe uma senha guardada para esta conta. Confirmando, a '
              'anterior é substituída e não há como recuperá-la.',
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Agora não'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(pending.isUpdate ? 'Substituir' : 'Salvar'),
        ),
      ],
    );
  }
}
