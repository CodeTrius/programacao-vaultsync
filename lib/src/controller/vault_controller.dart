import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';

import '../backup/vault_backup.dart';
import '../model/vault_entry.dart';
import '../security/quick_unlock.dart';
import '../security/sensitive_clipboard.dart';
import '../security/vault_crypto.dart';
import '../storage/vault_repository.dart';

enum VaultStatus { loading, needsSetup, locked, unlocked }

class VaultSessionSecret {
  const VaultSessionSecret({
    required this.id,
    required this.secretKey,
    required this.kdf,
    required this.mutationVersion,
    this.masterPassword,
  });

  final int id;
  final SecretKey secretKey;
  final KdfParameters kdf;
  final int mutationVersion;
  final String? masterPassword;
}

class VaultController extends ChangeNotifier {
  VaultController(
    this._repository, {
    QuickUnlockService? quickUnlockService,
    VaultBackupService? backupService,
    SensitiveClipboard? clipboard,
  }) : _quickUnlockService = quickUnlockService ?? QuickUnlockService(),
       _backupService = backupService ?? VaultBackupService(),
       _clipboard = clipboard ?? SensitiveClipboard();

  final VaultRepository _repository;
  final QuickUnlockService _quickUnlockService;
  final VaultBackupService _backupService;
  final SensitiveClipboard _clipboard;
  final Random _random = Random.secure();

  VaultStatus status = VaultStatus.loading;
  VaultDocument? _document;
  SecretKey? _secretKey;
  KdfParameters? _kdf;
  Uint8List? _sessionPassword;
  int _sessionId = 0;
  int _unlockGeneration = 0;
  int _localMutationVersion = 0;
  bool _localOperationBusy = false;
  bool _synchronizationBusy = false;
  bool _quickUnlockBusy = false;
  int? _synchronizationSessionId;
  String? errorMessage;
  UnlockedVault? _pendingBackup;
  VaultDocument? _restoreTarget;
  BackupPreview? _backupPreview;
  int? _restoreGeneration;
  int _backupPreparationId = 0;

  BackupPreview? get backupPreview => _backupPreview;

  List<VaultEntry> get entries => status == VaultStatus.unlocked
      ? (_document?.entries ?? const [])
      : const [];
  bool get isBusy =>
      _localOperationBusy || _synchronizationBusy || _quickUnlockBusy;
  bool get isUnlocked => status == VaultStatus.unlocked;
  bool get quickUnlockSupported => _quickUnlockService.supported;
  bool get quickUnlockEnabled => _quickUnlockService.enabled;
  bool get quickUnlockBusy => _quickUnlockBusy;
  String get quickUnlockName => switch (defaultTargetPlatform) {
    TargetPlatform.windows => 'Windows Hello',
    TargetPlatform.android => 'biometria ou PIN',
    _ => 'desbloqueio rápido',
  };
  int get sessionId => _sessionId;
  int get localMutationVersion => _localMutationVersion;
  VaultSessionSecret? get currentSessionSecret {
    final password = _sessionPassword;
    final secretKey = _secretKey;
    final kdf = _kdf;
    if (status != VaultStatus.unlocked || secretKey == null || kdf == null) {
      return null;
    }
    return VaultSessionSecret(
      id: _sessionId,
      secretKey: secretKey,
      kdf: kdf,
      mutationVersion: _localMutationVersion,
      masterPassword: password == null ? null : utf8.decode(password),
    );
  }

  Future<void> initialize() async {
    try {
      status = await _repository.exists()
          ? VaultStatus.locked
          : VaultStatus.needsSetup;
    } catch (_) {
      errorMessage = 'Não foi possível acessar o armazenamento local.';
      status = VaultStatus.needsSetup;
    }
    try {
      await _quickUnlockService.initialize();
    } catch (_) {
      _quickUnlockService.supported = false;
      _quickUnlockService.enabled = false;
    }
    notifyListeners();
  }

  Future<bool> createVault(String password) async {
    if (password.length < 12) {
      errorMessage = 'Use uma senha-mestra com pelo menos 12 caracteres.';
      notifyListeners();
      return false;
    }
    return _runUnlockOperation(password, () => _repository.create(password));
  }

  Future<bool> unlock(String password) {
    if (password.isEmpty) {
      errorMessage = 'Informe sua senha-mestra.';
      notifyListeners();
      return Future.value(false);
    }
    return _runUnlockOperation(password, () => _repository.unlock(password));
  }

  Future<bool> enableQuickUnlock() async {
    final secretKey = _secretKey;
    final kdf = _kdf;
    final generation = _unlockGeneration;
    if (!quickUnlockSupported ||
        status != VaultStatus.unlocked ||
        secretKey == null ||
        kdf == null ||
        isBusy) {
      errorMessage = quickUnlockSupported
          ? 'Desbloqueie o cofre antes de ativar o acesso rápido.'
          : 'Este dispositivo não oferece autenticação local compatível.';
      notifyListeners();
      return false;
    }

    _quickUnlockBusy = true;
    errorMessage = null;
    notifyListeners();
    try {
      final authorized = await _quickUnlockService.authorize(
        'Confirme sua identidade para ativar o acesso rápido ao VaultSync.',
      );
      if (!authorized) {
        errorMessage = 'A confirmação do dispositivo foi cancelada.';
        return false;
      }
      if (!_unlockIsCurrent(generation)) return false;
      await _quickUnlockService.save(secretKey, kdf);
      if (!_unlockIsCurrent(generation)) {
        await _quickUnlockService.disable();
        return false;
      }
      return true;
    } catch (_) {
      errorMessage =
          'Não foi possível ativar o desbloqueio rápido neste dispositivo.';
      return false;
    } finally {
      _quickUnlockBusy = false;
      notifyListeners();
    }
  }

  Future<bool> unlockQuickly() async {
    if (status != VaultStatus.locked ||
        !quickUnlockSupported ||
        !quickUnlockEnabled ||
        isBusy) {
      return false;
    }

    final generation = _unlockGeneration;
    QuickUnlockCredential? credential;
    _quickUnlockBusy = true;
    errorMessage = null;
    notifyListeners();
    try {
      final authorized = await _quickUnlockService.authorize(
        'Confirme sua identidade para desbloquear o VaultSync.',
      );
      if (!authorized) {
        errorMessage = 'A confirmação do dispositivo foi cancelada.';
        return false;
      }
      if (!_unlockIsCurrent(generation)) return false;
      credential = await _quickUnlockService.load();
      if (credential == null) {
        errorMessage =
            'O desbloqueio rápido não está mais configurado neste dispositivo.';
        return false;
      }
      if (!_unlockIsCurrent(generation)) return false;
      final unlocked = await _repository.unlockWithKey(
        credential.secretKey,
        credential.kdf,
      );
      if (!_unlockIsCurrent(generation)) return false;
      _document = unlocked.document;
      _secretKey = unlocked.secretKey;
      _kdf = unlocked.kdf;
      _clearSessionPassword();
      _sessionId++;
      status = VaultStatus.unlocked;
      touchActivity();
      credential = null;
      return true;
    } on VaultCryptoException {
      await _quickUnlockService.disable();
      errorMessage =
          'A chave rápida ficou desatualizada. Entre uma vez com a '
          'senha-mestra e ative o recurso novamente.';
      return false;
    } on FormatException {
      await _quickUnlockService.disable();
      errorMessage =
          'A configuração de desbloqueio rápido era inválida e foi removida.';
      return false;
    } catch (_) {
      errorMessage =
          'Não foi possível confirmar sua identidade. Use a senha-mestra.';
      return false;
    } finally {
      credential?.secretKey.destroy();
      _quickUnlockBusy = false;
      notifyListeners();
    }
  }

  Future<bool> disableQuickUnlock() async {
    if (status != VaultStatus.unlocked || isBusy) return false;
    _quickUnlockBusy = true;
    errorMessage = null;
    notifyListeners();
    try {
      await _quickUnlockService.disable();
      return true;
    } catch (_) {
      errorMessage = 'Não foi possível desativar o desbloqueio rápido.';
      return false;
    } finally {
      _quickUnlockBusy = false;
      notifyListeners();
    }
  }

  Future<bool> _runUnlockOperation(
    String password,
    Future<UnlockedVault> Function() operation,
  ) async {
    if (isBusy) return false;
    final generation = _unlockGeneration;
    _localOperationBusy = true;
    errorMessage = null;
    notifyListeners();
    try {
      final unlocked = await operation();
      if (!_unlockIsCurrent(generation)) {
        unlocked.secretKey.destroy();
        status = VaultStatus.locked;
        return false;
      }
      _document = unlocked.document;
      _secretKey = unlocked.secretKey;
      _kdf = unlocked.kdf;
      _setSessionPassword(password);
      status = VaultStatus.unlocked;
      touchActivity();
      return true;
    } on VaultCryptoException catch (error) {
      errorMessage = error.message;
      return false;
    } catch (_) {
      errorMessage = 'Não foi possível abrir o cofre.';
      return false;
    } finally {
      _localOperationBusy = false;
      notifyListeners();
    }
  }

  Future<Uint8List?> exportEncryptedBackup() async {
    final key = _secretKey;
    final kdf = _kdf;
    if (!isUnlocked || isBusy || key == null || kdf == null) return null;
    final generation = _unlockGeneration;
    _localOperationBusy = true;
    errorMessage = null;
    notifyListeners();
    try {
      final envelope = await _repository.readEnvelope();
      await _repository.unlockEnvelopeWithKey(key, kdf, envelope);
      if (!_unlockIsCurrent(generation)) return null;
      return _backupService.encode(envelope);
    } catch (_) {
      errorMessage = 'Não foi possível validar o cofre para exportar o backup.';
      return null;
    } finally {
      _localOperationBusy = false;
      notifyListeners();
    }
  }

  Future<bool> prepareBackupRestore(Uint8List bytes, String password) async {
    if (isBusy ||
        (status != VaultStatus.unlocked && status != VaultStatus.needsSetup)) {
      return false;
    }
    final generation = _unlockGeneration;
    final target = _document;
    final createsVault = status == VaultStatus.needsSetup;
    _clearBackupPreview();
    final preparationId = _backupPreparationId;
    _localOperationBusy = true;
    errorMessage = null;
    notifyListeners();
    UnlockedVault? backup;
    try {
      backup = await _backupService.open(bytes, password);
      if (preparationId != _backupPreparationId ||
          !_unlockIsCurrent(generation) ||
          !identical(target, _document)) {
        return false;
      }
      final additions = VaultBackupService.additions(backup.document, target);
      if ((target?.entries.length ?? 0) + additions.length >
          VaultBackupService.maxEntries) {
        throw const VaultBackupException(
          'A restauração ultrapassaria o limite de 10.000 credenciais.',
        );
      }
      _backupPreview = BackupPreview(
        totalCount: backup.document.entries.length,
        skippedCount: backup.document.entries.length - additions.length,
        snapshotAt: backup.document.updatedAt,
        createsVault: createsVault,
        additions: additions,
      );
      _pendingBackup = backup;
      _restoreTarget = target;
      _restoreGeneration = generation;
      backup = null;
      return true;
    } on VaultBackupException catch (error) {
      errorMessage = error.message;
      return false;
    } catch (_) {
      errorMessage = 'Não foi possível validar este backup.';
      return false;
    } finally {
      backup?.secretKey.destroy();
      _localOperationBusy = false;
      notifyListeners();
    }
  }

  Future<bool> restorePreparedBackup() async {
    final backup = _pendingBackup;
    final preview = _backupPreview;
    if (isBusy || backup == null || preview == null) return false;
    if (_restoreGeneration != _unlockGeneration ||
        !identical(_restoreTarget, _document) ||
        (preview.createsVault
            ? status != VaultStatus.needsSetup
            : !isUnlocked)) {
      discardBackupPreview();
      return false;
    }
    final now = DateTime.now().toUtc();
    final additions = VaultBackupService.additions(backup.document, _document)
        .map(
          (entry) => VaultEntry(
            // Identidade nova: exclusões antigas, inclusive remotas, não apagam a cópia restaurada.
            id: _newId(now),
            title: entry.title,
            username: entry.username,
            password: entry.password,
            url: entry.url,
            notes: entry.notes,
            createdAt: entry.createdAt,
            updatedAt: now,
            isFavorite: entry.isFavorite,
          ),
        )
        .toList();
    if (!preview.createsVault) {
      if (additions.isEmpty) {
        discardBackupPreview();
        return true;
      }
      return _persist(
        _document!.copyWith(entries: [..._document!.entries, ...additions]),
        _secretKey!,
        _kdf!,
      );
    }

    final generation = _unlockGeneration;
    final next = VaultDocument.empty().copyWith(entries: additions);
    _localOperationBusy = true;
    errorMessage = null;
    notifyListeners();
    try {
      if (await _repository.exists()) {
        throw const VaultBackupException(
          'Já existe um cofre neste dispositivo. Abra-o antes de restaurar.',
        );
      }
      if (!_unlockIsCurrent(generation)) return false;
      await _repository.save(next, backup.secretKey, backup.kdf);
      if (generation == _unlockGeneration) {
        _document = next;
        _secretKey = backup.secretKey;
        _kdf = backup.kdf;
        _clearSessionPassword();
        _sessionId++;
        status = VaultStatus.unlocked;
        touchActivity();
      touchActivity();
        _pendingBackup = null; // Transfere a chave para a sessão atual.
      } else {
        status = VaultStatus.locked;
      }
      _clearBackupPreview();
      _localMutationVersion++;
      return true;
    } on VaultBackupException catch (error) {
      errorMessage = error.message;
      return false;
    } catch (_) {
      errorMessage = 'Não foi possível gravar o cofre restaurado.';
      return false;
    } finally {
      _localOperationBusy = false;
      notifyListeners();
    }
  }

  void discardBackupPreview({bool notify = true}) {
    _clearBackupPreview();
    if (notify) notifyListeners();
  }

  void _clearBackupPreview() {
    _backupPreparationId++;
    _pendingBackup?.secretKey.destroy();
    _pendingBackup = null;
    _backupPreview = null;
    _restoreTarget = null;
    _restoreGeneration = null;
  }

  Future<bool> saveEntry({
    VaultEntry? existing,
    required String title,
    required String username,
    required String password,
    required String url,
    required String notes,
  }) async {
    if (isBusy) return false;
    final document = _document;
    final secretKey = _secretKey;
    final kdf = _kdf;
    if (document == null || secretKey == null || kdf == null) return false;

    final now = DateTime.now().toUtc();
    final entry = existing == null
        ? VaultEntry(
            id: _newId(now),
            title: title.trim(),
            username: username.trim(),
            password: password,
            url: url.trim(),
            notes: notes.trim(),
            createdAt: now,
            updatedAt: now,
          )
        : existing.copyWith(
            title: title.trim(),
            username: username.trim(),
            password: password,
            url: url.trim(),
            notes: notes.trim(),
            updatedAt: now,
          );

    final entries = [...document.entries];
    final index = entries.indexWhere((item) => item.id == entry.id);
    if (index == -1) {
      entries.add(entry);
    } else {
      entries[index] = entry;
    }
    return _persist(
      document.copyWith(
        entries: entries,
        tombstones: document.tombstones
            .where((item) => item.entryId != entry.id)
            .toList(),
      ),
      secretKey,
      kdf,
    );
  }

  Future<void> toggleFavorite(VaultEntry entry) async {
    if (isBusy) return;
    final document = _document;
    final secretKey = _secretKey;
    final kdf = _kdf;
    if (document == null || secretKey == null || kdf == null) return;
    final entries = document.entries
        .map(
          (item) => item.id == entry.id
              ? item.copyWith(
                  isFavorite: !item.isFavorite,
                  updatedAt: DateTime.now().toUtc(),
                )
              : item,
        )
        .toList();
    await _persist(document.copyWith(entries: entries), secretKey, kdf);
  }

  Future<void> deleteEntry(VaultEntry entry) async {
    if (isBusy) return;
    final document = _document;
    final secretKey = _secretKey;
    final kdf = _kdf;
    if (document == null || secretKey == null || kdf == null) return;
    final entries = document.entries
        .where((item) => item.id != entry.id)
        .toList();
    final deletedAt = DateTime.now().toUtc();
    final tombstones = [
      ...document.tombstones.where((item) => item.entryId != entry.id),
      VaultTombstone(entryId: entry.id, deletedAt: deletedAt),
    ];
    await _persist(
      document.copyWith(entries: entries, tombstones: tombstones),
      secretKey,
      kdf,
    );
  }

  Future<bool> _persist(
    VaultDocument next,
    SecretKey secretKey,
    KdfParameters kdf,
  ) async {
    final operationSessionId = _sessionId;
    _localOperationBusy = true;
    errorMessage = null;
    notifyListeners();
    try {
      await _repository.save(next, secretKey, kdf);
      _clearBackupPreview();
      if (status == VaultStatus.unlocked && operationSessionId == _sessionId) {
        _document = next;
      }
      _localMutationVersion++;
      return true;
    } catch (_) {
      errorMessage = 'Não foi possível salvar a alteração.';
      return false;
    } finally {
      _localOperationBusy = false;
      notifyListeners();
    }
  }

  Future<bool> copyToClipboard(String value, {required bool sensitive}) {
    if (!isUnlocked) return Future.value(false);
    final session = _sessionId;
    return _clipboard.copy(
      value,
      sensitive: sensitive,
      isAllowed: () => isUnlocked && session == _sessionId,
    );
  }

  void retryClipboardClear() => unawaited(_clipboard.retryClear());

  /// Padrão de 15 minutos. Uma sessão que atende o navegador sem confirmação a
  /// cada preenchimento não pode ficar destravada indefinidamente.
  static const defaultIdleTimeout = Duration(minutes: 15);

  Duration _idleTimeout = defaultIdleTimeout;
  Timer? _idleTimer;

  Duration get idleTimeout => _idleTimeout;

  /// Se minimizar a janela deve trancar o cofre.
  ///
  /// Com o bloqueio automático desligado o usuário pediu para permanecer
  /// destravado até trancar à mão; minimizar não pode desfazer isso pelas
  /// costas. Fechar o aplicativo continua trancando em qualquer caso.
  bool get locksWhenHidden => _idleTimeout != Duration.zero;

  /// [Duration.zero] desliga o bloqueio automático.
  void configureIdleTimeout(Duration value) {
    _idleTimeout = value.isNegative ? Duration.zero : value;
    touchActivity();
    // touchActivity() mexe só no timer; sem notificar, a tela de ajuste não
    // mostraria a opção escolhida.
    notifyListeners();
  }

  /// Reinicia a contagem de ociosidade. Precisa ser chamado a cada interação e
  /// a cada preenchimento servido ao navegador: sem isso o cofre trancaria no
  /// meio de uma sessão de trabalho contínua.
  void touchActivity() {
    _idleTimer?.cancel();
    _idleTimer = null;
    if (status != VaultStatus.unlocked || _idleTimeout == Duration.zero) return;
    _idleTimer = Timer(_idleTimeout, _lockForIdle);
  }

  void _lockForIdle() {
    if (status != VaultStatus.unlocked) return;
    lock();
    // lock() zera errorMessage; a mensagem explica o bloqueio inesperado.
    errorMessage = 'Cofre bloqueado por inatividade.';
    notifyListeners();
  }

  void lock({bool clearClipboard = true}) {
    _idleTimer?.cancel();
    _idleTimer = null;
    if (clearClipboard) unawaited(_clipboard.clear());
    // Cancela também respostas tardias quando o cofre já está bloqueado.
    _unlockGeneration++;
    final hadPreview = _backupPreview != null;
    _clearBackupPreview();
    if (status != VaultStatus.unlocked) {
      if (hadPreview) notifyListeners();
      return;
    }
    _document = null;
    _secretKey?.destroy();
    _secretKey = null;
    _kdf = null;
    _clearSessionPassword();
    _sessionId++;
    errorMessage = null;
    status = VaultStatus.locked;
    notifyListeners();
  }

  bool _unlockIsCurrent(int generation) {
    if (generation == _unlockGeneration) return true;
    errorMessage =
        'A autenticação foi interrompida. Tente desbloquear novamente.';
    return false;
  }

  bool beginSynchronization({required int sessionId}) {
    if (status != VaultStatus.unlocked || sessionId != _sessionId || isBusy) {
      return false;
    }
    _synchronizationBusy = true;
    _synchronizationSessionId = sessionId;
    notifyListeners();
    return true;
  }

  void endSynchronization({required int sessionId}) {
    if (!_synchronizationBusy || _synchronizationSessionId != sessionId) {
      return;
    }
    _synchronizationBusy = false;
    _synchronizationSessionId = null;
    notifyListeners();
  }

  bool adoptSyncedVault(
    UnlockedVault unlocked, {
    required int sessionId,
    required int mutationVersion,
  }) {
    if (status != VaultStatus.unlocked ||
        sessionId != _sessionId ||
        mutationVersion != _localMutationVersion ||
        !_synchronizationBusy ||
        _synchronizationSessionId != sessionId) {
      return false;
    }
    _document = unlocked.document;
    _secretKey = unlocked.secretKey;
    _kdf = unlocked.kdf;
    errorMessage = null;
    _clearBackupPreview();
    notifyListeners();
    return true;
  }

  void _setSessionPassword(String password) {
    _clearSessionPassword();
    _sessionPassword = Uint8List.fromList(utf8.encode(password));
    _sessionId++;
  }

  void _clearSessionPassword() {
    final password = _sessionPassword;
    if (password != null) password.fillRange(0, password.length, 0);
    _sessionPassword = null;
  }

  String _newId(DateTime now) {
    final randomPart = List<int>.generate(
      12,
      (_) => _random.nextInt(256),
    ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
    return '${now.microsecondsSinceEpoch.toRadixString(16)}-$randomPart';
  }

  @override
  void dispose() {
    _idleTimer?.cancel();
    _idleTimer = null;
    _clipboard.dispose();
    _clearBackupPreview();
    _clearSessionPassword();
    super.dispose();
  }
}
