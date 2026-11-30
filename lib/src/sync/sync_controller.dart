import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../controller/vault_controller.dart';
import '../security/vault_crypto.dart';
import '../security/sync_account_binding.dart';
import '../storage/device_identity_store.dart';
import '../storage/vault_repository.dart';
import 'sync_coordinator.dart';
import 'supabase_config.dart';
import 'vault_remote.dart';

enum VaultSyncState { idle, scheduled, syncing, upToDate, offline, error }

class SyncController extends ChangeNotifier {
  factory SyncController({
    required VaultRepository repository,
    required VaultController vaultController,
    required SupabaseClient? client,
    String? configurationError,
    DeviceIdentityStore? deviceIdentityStore,
  }) => SyncController._(
    repository,
    vaultController,
    client,
    null,
    configurationError,
    deviceIdentityStore ?? DeviceIdentityStore(),
    null,
    const Duration(milliseconds: 1200),
    const Duration(seconds: 30),
    const Duration(seconds: 15),
    projectId: SupabaseConfig.url,
  );

  @visibleForTesting
  factory SyncController.forTesting({
    required VaultRepository repository,
    required VaultController vaultController,
    required VaultRemote remote,
    required bool Function() isSignedIn,
    required DeviceIdentityStore deviceIdentityStore,
    required SyncAccountBinding accountBinding,
    required String? Function() userId,
    Duration autoSyncDelay = const Duration(milliseconds: 20),
    Duration pollInterval = const Duration(milliseconds: 100),
    Duration networkTimeout = const Duration(seconds: 2),
  }) => SyncController._(
    repository,
    vaultController,
    null,
    remote,
    null,
    deviceIdentityStore,
    isSignedIn,
    autoSyncDelay,
    pollInterval,
    networkTimeout,
    accountBinding: accountBinding,
    userId: userId,
    projectId: 'test-project',
  );

  SyncController._(
    this._repository,
    this._vaultController,
    this._client,
    this._remote,
    this._configurationError,
    this._deviceIdentityStore,
    this._signedInOverride,
    this._autoSyncDelay,
    this._pollInterval,
    this._networkTimeout, {
    SyncAccountBinding? accountBinding,
    String? Function()? userId,
    required this.projectId,
  }) : _accountBinding = accountBinding ?? SyncAccountBinding(),
       _userIdOverride = userId {
    _observedAccount = _currentAccount;
    _observedMutationVersion = _vaultController.localMutationVersion;
    _vaultController.addListener(_onVaultChanged);
    _authSubscription = _client?.auth.onAuthStateChange.listen(
      _onAuthStateChanged,
      onError: (Object _, StackTrace _) {
        syncState = VaultSyncState.offline;
        message = 'A sessão encontrou um erro de rede. Tentaremos novamente.';
        messageIsError = true;
        _notify();
      },
    );
    unawaited(_initializeBinding());
  }

  final VaultRepository _repository;
  final VaultController _vaultController;
  final SupabaseClient? _client;
  final VaultRemote? _remote;
  final String? _configurationError;
  final DeviceIdentityStore _deviceIdentityStore;
  final bool Function()? _signedInOverride;
  final Duration _autoSyncDelay;
  final Duration _pollInterval;
  final Duration _networkTimeout;
  final SyncAccountBinding _accountBinding;
  final String? Function()? _userIdOverride;
  final String projectId;
  String? _boundAccount;
  String? _observedAccount;
  bool _bindingLoaded = false;
  bool _bindingError = false;
  int _accountGeneration = 0;

  StreamSubscription<AuthState>? _authSubscription;
  Timer? _autoSyncTimer;
  Timer? _pollTimer;
  int? _observedSessionId;
  late int _observedMutationVersion;
  bool _pendingSync = false;
  bool _disposed = false;
  int? _lastServerRevision;

  bool isBusy = false;
  String? message;
  bool messageIsError = false;
  SyncAction? lastAction;
  DateTime? lastSyncedAt;
  VaultSyncState syncState = VaultSyncState.idle;

  bool get isConfigured => _client != null || _remote != null;
  bool get isSignedIn =>
      _signedInOverride?.call() ?? _client?.auth.currentSession != null;
  String? get email => _client?.auth.currentUser?.email;
  String? get configurationError => _configurationError;
  String? get _currentAccount {
    final userId = _userIdOverride?.call() ?? _client?.auth.currentUser?.id;
    if (!isSignedIn || userId == null) return null;
    return SyncAccountBinding.identity(projectId, userId);
  }

  bool get needsAccountBinding =>
      _bindingLoaded && !_bindingError && _boundAccount == null && isSignedIn;
  bool get accountMismatch =>
      _bindingLoaded &&
      _boundAccount != null &&
      _currentAccount != null &&
      _boundAccount != _currentAccount;
  bool get accountBindingReady =>
      _bindingLoaded &&
      !_bindingError &&
      _currentAccount != null &&
      _boundAccount == _currentAccount;

  String get accountBindingMessage => _bindingError
      ? 'Não foi possível verificar o vínculo protegido. Nenhum cofre será enviado.'
      : !_bindingLoaded
      ? 'Verificando a conta vinculada…'
      : accountMismatch
      ? 'Este cofre pertence a outra conta. Entre na conta original. Nenhum dado será enviado para esta conta.'
      : 'Confirme uma vez que este cofre deve sincronizar com a conta exibida. Confira o e-mail antes de vincular.';

  Future<void> _initializeBinding() async {
    try {
      _boundAccount = await _accountBinding.readOwner();
    } catch (_) {
      _bindingError = true;
    }
    if (_disposed) return;
    _bindingLoaded = true;
    _updateBindingStatus();
    _onVaultChanged();
    _notify();
  }

  void _updateBindingStatus() {
    if (isSignedIn && !accountBindingReady) {
      _markFatalError(accountBindingMessage);
    }
  }

  Future<bool> confirmAccountBinding() async {
    final account = _currentAccount;
    if (!needsAccountBinding ||
        account == null ||
        isBusy ||
        _vaultController.isBusy ||
        !_vaultController.isUnlocked) {
      return false;
    }
    final generation = _accountGeneration;
    final sessionId = _vaultController.sessionId;
    isBusy = true;
    _notify();
    try {
      await _accountBinding.bindIfUnbound(account);
      _boundAccount = account;
      if (_disposed ||
          generation != _accountGeneration ||
          account != _currentAccount ||
          !_vaultController.isUnlocked ||
          sessionId != _vaultController.sessionId) {
        return false;
      }
      message =
          'Cofre vinculado à conta. A sincronização automática está ativa.';
      messageIsError = false;
      return true;
    } catch (_) {
      _bindingError = true;
      _markFatalError(
        'Não foi possível salvar o vínculo protegido. Nenhum dado foi enviado.',
      );
      return false;
    } finally {
      isBusy = false;
      if (!_disposed) {
        _updateBindingStatus();
        _scheduleAutoSync(immediate: true);
        _ensurePolling();
        _notify();
      }
    }
  }

  VaultRemote _captureRemote() => _remote ?? SupabaseVaultRemote(_client!);

  String get statusLabel => needsAccountBinding
      ? 'Vincular conta'
      : switch (syncState) {
          VaultSyncState.idle => 'Sincronizar',
          VaultSyncState.scheduled => 'Salvando…',
          VaultSyncState.syncing => 'Sincronizando',
          VaultSyncState.upToDate => 'Atualizado',
          VaultSyncState.offline => 'Offline',
          VaultSyncState.error => 'Erro no sync',
        };

  String get statusTooltip {
    if (isSignedIn && !accountBindingReady) return accountBindingMessage;
    final lastSync = lastSyncedAt;
    if (lastSync == null) {
      return switch (syncState) {
        VaultSyncState.offline => 'Sem conexão. Toque para tentar novamente.',
        VaultSyncState.error => 'A sincronização precisa de atenção.',
        _ => 'Sincronização automática ativa. Toque para sincronizar agora.',
      };
    }
    final local = lastSync.toLocal();
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return 'Última sincronização às $hour:$minute. Toque para verificar agora.';
  }

  Future<bool> signIn({required String email, required String password}) async {
    if (!_validateCredentials(email, password)) return false;
    return _runAccountOperation(() async {
      await _client!.auth.signInWithPassword(
        email: email.trim(),
        password: password,
      );
      message = accountBindingReady
          ? 'Conta conectada. A sincronização automática está ativa.'
          : accountBindingMessage;
      return true;
    });
  }

  Future<bool> signUp({required String email, required String password}) async {
    if (!_validateCredentials(email, password)) return false;
    if (password.length < 12) {
      _setError('Use pelo menos 12 caracteres na senha da conta.');
      return false;
    }
    return _runAccountOperation(() async {
      final response = await _client!.auth.signUp(
        email: email.trim(),
        password: password,
        emailRedirectTo: SupabaseConfig.authCallbackUrl,
      );
      message = response.session == null
          ? 'Conta criada. Confirme o e-mail; o link voltará ao VaultSync.'
          : 'Conta criada e conectada. Confirme o vínculo do cofre para sincronizar.';
      return true;
    });
  }

  Future<bool> synchronize() => _synchronize(automatic: false);

  Future<bool> _synchronize({required bool automatic}) async {
    if (!isSignedIn || !isConfigured) {
      if (!automatic) _setError('Entre na sua conta antes de sincronizar.');
      return false;
    }
    if (!accountBindingReady) {
      _markFatalError(accountBindingMessage);
      _notify();
      return false;
    }
    final vaultSession = _vaultController.currentSessionSecret;
    if (vaultSession == null) {
      if (!automatic) _setError('Desbloqueie o cofre antes de sincronizar.');
      return false;
    }
    if (isBusy || _vaultController.isBusy) {
      if (automatic) {
        _pendingSync = true;
        _retrySoon();
      } else {
        _setError('Aguarde a operação atual terminar e tente novamente.');
      }
      return false;
    }
    if (!_vaultController.beginSynchronization(sessionId: vaultSession.id)) {
      if (automatic) {
        _pendingSync = true;
        _retrySoon();
      } else {
        _setError('Aguarde a operação atual terminar e tente novamente.');
      }
      return false;
    }

    _autoSyncTimer?.cancel();
    _autoSyncTimer = null;
    _pendingSync = false;
    isBusy = true;
    syncState = VaultSyncState.syncing;
    message = null;
    messageIsError = false;
    _notify();

    final account = _currentAccount;
    final accountGeneration = _accountGeneration;
    bool isCurrent() =>
        !_disposed &&
        account == _currentAccount &&
        accountGeneration == _accountGeneration &&
        accountBindingReady &&
        _vaultController.isUnlocked &&
        _vaultController.sessionId == vaultSession.id;
    try {
      final remote = _captureRemote();
      final deviceId = await _deviceIdentityStore.loadOrCreate();
      if (!isCurrent()) {
        throw const VaultSyncException(
          'A sessão mudou. Sincronização interrompida.',
        );
      }
      final outcome =
          await VaultSyncCoordinator(
            repository: _repository,
            remote: remote,
          ).synchronize(
            masterPassword: vaultSession.masterPassword,
            secretKey: vaultSession.secretKey,
            keyKdf: vaultSession.kdf,
            deviceId: deviceId,
            isCurrent: isCurrent,
            onLocalCommit: (vault) {
              if (!isCurrent() ||
                  !_vaultController.adoptSyncedVault(
                    vault,
                    sessionId: vaultSession.id,
                    mutationVersion: vaultSession.mutationVersion,
                  )) {
                throw const VaultSyncException(
                  'O cofre foi bloqueado durante a sincronização.',
                );
              }
            },
          );
      if (!isCurrent()) {
        throw const VaultSyncException(
          'A sessão mudou. Sincronização interrompida.',
        );
      }
      final adopted = _vaultController.adoptSyncedVault(
        outcome.vault,
        sessionId: vaultSession.id,
        mutationVersion: vaultSession.mutationVersion,
      );
      if (!adopted) {
        throw const VaultSyncException(
          'O cofre foi bloqueado durante a sincronização. '
          'Desbloqueie-o e tente novamente.',
        );
      }
      _lastServerRevision = outcome.serverRevision;
      lastSyncedAt = DateTime.now();
      lastAction = outcome.action;
      syncState = VaultSyncState.upToDate;
      messageIsError = false;
      message = switch (outcome.action) {
        SyncAction.uploaded => 'Cofre enviado com segurança.',
        SyncAction.downloaded => 'Cofre deste dispositivo atualizado.',
        SyncAction.merged => 'Alterações dos dispositivos foram mescladas.',
        SyncAction.linked => 'Dispositivo vinculado ao cofre remoto.',
        SyncAction.upToDate => 'O cofre já está sincronizado.',
      };
      return true;
    } on SocketException {
      _markOffline();
      return false;
    } on TimeoutException {
      _markOffline();
      return false;
    } on AuthException catch (error) {
      _markFatalError(error.message);
      return false;
    } on VaultCryptoException {
      _markFatalError(
        vaultSession.masterPassword == null
            ? 'A chave rápida não abre a cópia remota. Bloqueie o cofre, '
                  'entre uma vez com a senha-mestra e sincronize novamente.'
            : 'A senha-mestra não abre uma das cópias do cofre. '
                  'Use a mesma senha nos dois dispositivos.',
      );
      return false;
    } on VaultSyncException catch (error) {
      _markFatalError(error.message);
      return false;
    } on PostgrestException {
      _markFatalError(
        'O servidor recusou a sincronização. Confira a migration e o RLS.',
      );
      return false;
    } catch (_) {
      _markOffline();
      return false;
    } finally {
      isBusy = false;
      _vaultController.endSynchronization(sessionId: vaultSession.id);
      _notify();
      _ensurePolling();
    }
  }

  Future<void> signOut() async {
    if (_client == null) return;
    await _runAccountOperation(() async {
      await _client.auth.signOut();
      lastAction = null;
      lastSyncedAt = null;
      _lastServerRevision = null;
      message = 'Sessão de sincronização encerrada.';
      return true;
    });
  }

  void _onVaultChanged() {
    if (_disposed) return;
    final mutationVersion = _vaultController.localMutationVersion;
    final mutationChanged = mutationVersion != _observedMutationVersion;
    _observedMutationVersion = mutationVersion;

    if (!_vaultController.isUnlocked) {
      _observedSessionId = null;
      _cancelTimers();
      if (!isBusy) syncState = VaultSyncState.idle;
      _notify();
      return;
    }

    final currentSessionId = _vaultController.sessionId;
    final sessionChanged = currentSessionId != _observedSessionId;
    _observedSessionId = currentSessionId;
    _ensurePolling();
    if (!isSignedIn) return;
    if (sessionChanged) {
      _scheduleAutoSync(immediate: true);
    } else if (mutationChanged) {
      _scheduleAutoSync();
    }
  }

  void _onAuthStateChanged(AuthState _) {
    if (_disposed) return;
    final account = _currentAccount;
    if (account != _observedAccount) {
      final hadAccount = _observedAccount != null;
      _observedAccount = account;
      _accountGeneration++;
      _pendingSync = false;
      _lastServerRevision = null;
      lastAction = null;
      lastSyncedAt = null;
      _cancelTimers();
      syncState = VaultSyncState.idle;
      if (hadAccount) _vaultController.lock();
      _updateBindingStatus();
      _ensurePolling();
      _scheduleAutoSync(immediate: true);
    }
    _notify();
  }

  @visibleForTesting
  void refreshAccountForTesting() =>
      _onAuthStateChanged(AuthState(AuthChangeEvent.signedIn, null));

  void _scheduleAutoSync({bool immediate = false}) {
    if (!_canSynchronize) return;
    _pendingSync = true;
    _autoSyncTimer?.cancel();
    syncState = VaultSyncState.scheduled;
    messageIsError = false;
    _notify();
    _autoSyncTimer = Timer(
      immediate ? Duration.zero : _autoSyncDelay,
      () => unawaited(_synchronize(automatic: true)),
    );
  }

  void _retrySoon() {
    if (!_canSynchronize) return;
    _autoSyncTimer?.cancel();
    syncState = VaultSyncState.scheduled;
    _notify();
    _autoSyncTimer = Timer(
      const Duration(milliseconds: 500),
      () => unawaited(_synchronize(automatic: true)),
    );
  }

  void _ensurePolling() {
    if (!_canSynchronize) {
      _pollTimer?.cancel();
      _pollTimer = null;
      return;
    }
    _pollTimer ??= Timer.periodic(
      _pollInterval,
      (_) => unawaited(_pollForRemoteChanges()),
    );
  }

  Future<void> _pollForRemoteChanges() async {
    if (!_canSynchronize ||
        isBusy ||
        _vaultController.isBusy ||
        syncState == VaultSyncState.error) {
      return;
    }
    if (_pendingSync) {
      await _synchronize(automatic: true);
      return;
    }

    try {
      final account = _currentAccount;
      final generation = _accountGeneration;
      final remoteRevision = await _captureRemote()
          .fetchServerRevision()
          .timeout(_networkTimeout);
      if (!_canSynchronize ||
          account != _currentAccount ||
          generation != _accountGeneration) {
        return;
      }
      if (_lastServerRevision == null ||
          remoteRevision != _lastServerRevision) {
        _scheduleAutoSync(immediate: true);
      } else if (syncState == VaultSyncState.offline) {
        syncState = VaultSyncState.upToDate;
        message = 'Conexão restabelecida. O cofre está atualizado.';
        messageIsError = false;
        _notify();
      }
    } on Object {
      if (_canSynchronize) _markOffline(queueSync: false);
      _notify();
    }
  }

  bool get _canSynchronize =>
      !_disposed &&
      accountBindingReady &&
      isConfigured &&
      _vaultController.isUnlocked;

  void _markOffline({bool queueSync = true}) {
    _pendingSync = queueSync || _pendingSync;
    syncState = VaultSyncState.offline;
    message =
        'Sem conexão. As alterações estão seguras neste dispositivo e '
        'serão sincronizadas automaticamente.';
    messageIsError = true;
  }

  void _markFatalError(String value) {
    _pendingSync = false;
    syncState = VaultSyncState.error;
    message = value;
    messageIsError = true;
  }

  bool _validateCredentials(String email, String password) {
    if (_client == null) {
      _setError(_configurationError ?? 'Supabase ainda não foi configurado.');
      return false;
    }
    final normalized = email.trim();
    if (!normalized.contains('@') || normalized.startsWith('@')) {
      _setError('Informe um e-mail válido.');
      return false;
    }
    if (password.isEmpty) {
      _setError('Informe a senha da conta.');
      return false;
    }
    return true;
  }

  Future<bool> _runAccountOperation(Future<bool> Function() operation) async {
    if (isBusy || _vaultController.isBusy) return false;
    isBusy = true;
    message = null;
    messageIsError = false;
    _notify();
    try {
      return await operation();
    } on AuthException catch (error) {
      _setError(error.message);
      return false;
    } catch (_) {
      _setError('Não foi possível comunicar com o serviço de sincronização.');
      return false;
    } finally {
      isBusy = false;
      _notify();
    }
  }

  void _setError(String value) {
    message = value;
    messageIsError = true;
    _notify();
  }

  void _cancelTimers() {
    _autoSyncTimer?.cancel();
    _autoSyncTimer = null;
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelTimers();
    _vaultController.removeListener(_onVaultChanged);
    final subscription = _authSubscription;
    if (subscription != null) unawaited(subscription.cancel());
    super.dispose();
  }
}
