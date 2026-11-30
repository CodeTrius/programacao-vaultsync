import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vaultsync/src/controller/vault_controller.dart';
import 'package:vaultsync/src/security/vault_crypto.dart';
import 'package:vaultsync/src/storage/vault_repository.dart';

const _password = 'frase-mestra-de-teste';
const _timeout = Duration(milliseconds: 60);
// Folga suficiente para o timer disparar sem tornar o teste sensível a carga.
const _afterTimeout = Duration(milliseconds: 220);

void main() {
  late Directory directory;
  late VaultController controller;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('vaultsync_idle_');
    controller = VaultController(
      VaultRepository(
        crypto: VaultCrypto(memory: 8 * 1024, iterations: 1),
        directoryProvider: () async => directory,
      ),
    );
    await controller.initialize();
  });

  tearDown(() async {
    controller.dispose();
    await directory.delete(recursive: true);
  });

  test('o padrão são 15 minutos', () {
    expect(VaultController.defaultIdleTimeout, const Duration(minutes: 15));
    expect(controller.idleTimeout, VaultController.defaultIdleTimeout);
  });

  test('tranca sozinho depois do tempo ocioso', () async {
    expect(await controller.createVault(_password), isTrue);
    controller.configureIdleTimeout(_timeout);
    expect(controller.isUnlocked, isTrue);

    await Future<void>.delayed(_afterTimeout);

    expect(controller.isUnlocked, isFalse);
    expect(controller.status, VaultStatus.locked);
    // O bloqueio precisa descartar a chave, não só mudar o estado.
    expect(controller.currentSessionSecret, isNull);
    expect(controller.entries, isEmpty);
    expect(controller.errorMessage, 'Cofre bloqueado por inatividade.');
  });

  test('atividade adia o bloqueio', () async {
    expect(await controller.createVault(_password), isTrue);
    controller.configureIdleTimeout(_timeout);

    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 30));
      controller.touchActivity();
    }

    expect(
      controller.isUnlocked,
      isTrue,
      reason: 'atividade contínua não deveria deixar o timer vencer',
    );
  });

  test('Duration.zero desliga o bloqueio automático', () async {
    expect(await controller.createVault(_password), isTrue);
    controller.configureIdleTimeout(Duration.zero);

    await Future<void>.delayed(_afterTimeout);

    expect(controller.isUnlocked, isTrue);
  });

  test('valor negativo é tratado como desligado, não como imediato', () async {
    expect(await controller.createVault(_password), isTrue);
    controller.configureIdleTimeout(const Duration(seconds: -1));

    expect(controller.idleTimeout, Duration.zero);
    await Future<void>.delayed(_afterTimeout);
    expect(controller.isUnlocked, isTrue);
  });

  test('bloqueio manual cancela o timer pendente', () async {
    expect(await controller.createVault(_password), isTrue);
    controller.configureIdleTimeout(_timeout);
    controller.lock();
    expect(controller.isUnlocked, isFalse);

    await Future<void>.delayed(_afterTimeout);

    // O timer atrasado não pode sobrescrever a mensagem de um bloqueio manual.
    expect(controller.errorMessage, isNull);
  });

  test('a sessão vira ao trancar por inatividade', () async {
    expect(await controller.createVault(_password), isTrue);
    final before = controller.sessionId;
    controller.configureIdleTimeout(_timeout);

    await Future<void>.delayed(_afterTimeout);

    expect(controller.sessionId, greaterThan(before));
  });

  test('mudar o ajuste notifica quem observa', () {
    var notifications = 0;
    void listener() => notifications++;
    controller.addListener(listener);
    addTearDown(() => controller.removeListener(listener));

    controller.configureIdleTimeout(Duration.zero);
    expect(
      notifications,
      greaterThan(0),
      reason: 'sem notificar, a tela de ajuste não mostra a opção escolhida',
    );

    final before = notifications;
    controller.configureIdleTimeout(const Duration(minutes: 5));
    expect(notifications, greaterThan(before));
    expect(controller.idleTimeout, const Duration(minutes: 5));
  });

  group('minimizar', () {
    test('tranca enquanto houver bloqueio automático', () {
      controller.configureIdleTimeout(const Duration(minutes: 15));
      expect(controller.locksWhenHidden, isTrue);
      controller.configureIdleTimeout(const Duration(minutes: 1));
      expect(controller.locksWhenHidden, isTrue);
    });

    test('não tranca com o bloqueio automático desligado', () {
      controller.configureIdleTimeout(Duration.zero);
      expect(
        controller.locksWhenHidden,
        isFalse,
        reason: 'quem pediu para ficar destravado não perde a sessão ao '
            'minimizar a janela',
      );
    });

    test('a sessão sobrevive a minimizar quando desligado', () async {
      expect(await controller.createVault(_password), isTrue);
      controller.configureIdleTimeout(Duration.zero);

      // Reproduz o que app.dart faz ao receber hidden/paused.
      if (controller.locksWhenHidden) controller.lock(clearClipboard: false);

      expect(controller.isUnlocked, isTrue);
      expect(controller.currentSessionSecret, isNotNull);
    });
  });

  test('destravar de novo reinicia a contagem', () async {
    expect(await controller.createVault(_password), isTrue);
    controller.configureIdleTimeout(_timeout);
    await Future<void>.delayed(_afterTimeout);
    expect(controller.isUnlocked, isFalse);

    expect(await controller.unlock(_password), isTrue);
    expect(controller.isUnlocked, isTrue);
    await Future<void>.delayed(_afterTimeout);
    expect(
      controller.isUnlocked,
      isFalse,
      reason: 'o timer precisa valer também para a sessão seguinte',
    );
  });
}
