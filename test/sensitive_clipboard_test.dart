import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:vaultsync/src/controller/vault_controller.dart';
import 'package:vaultsync/src/security/sensitive_clipboard.dart';
import 'package:vaultsync/src/storage/vault_repository.dart';

void main() {
  late _Clipboard access;
  late SensitiveClipboard clipboard;
  late VaultController controller;
  setUp(() {
    access = _Clipboard();
    clipboard = SensitiveClipboard(
      access: access,
      clearAfter: const Duration(milliseconds: 20),
    );
    controller = VaultController(VaultRepository(), clipboard: clipboard)
      ..status = VaultStatus.unlocked;
  });
  tearDown(() => controller.dispose());

  test('bloquear limpa a senha mesmo antes do prazo de 30 segundos', () async {
    expect(
      await controller.copyToClipboard('segredo', sensitive: true),
      isTrue,
    );
    controller.lock();
    await clipboard.retryClear();
    expect(access.value, '');
  });
  test('cópia recusada não deixa a senha anterior sem limpeza', () async {
    expect(await clipboard.copy('segredo', sensitive: true, isAllowed: () => true), isTrue);
    expect(await clipboard.copy('outro', sensitive: true, isAllowed: () => false), isFalse);
    expect(access.value, '');
  });
  test('cópia recusada preserva conteúdo externo', () async {
    await clipboard.copy('segredo', sensitive: true, isAllowed: () => true);
    access.value = 'externo';
    expect(await clipboard.copy('outro', sensitive: true, isAllowed: () => false), isFalse);
    expect(access.value, 'externo');
  });
  test('temporizador continua independente da tela', () async {
    await controller.copyToClipboard('segredo', sensitive: true);
    controller.lock(clearClipboard: false);
    expect(access.value, 'segredo'); // Há tempo para colar no app de destino.
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(access.value, '');
  });
  test('não apaga conteúdo copiado em outro aplicativo', () async {
    await controller.copyToClipboard('segredo', sensitive: true);
    access.value = 'texto externo';
    controller.lock();
    await clipboard.retryClear();
    expect(access.value, 'texto externo');
  });
  test('cópia tardia depois de bloquear também é limpa', () async {
    final gate = Completer<void>();
    access.pendingWrite = gate;
    final copied = controller.copyToClipboard('segredo', sensitive: true);
    await Future<void>.delayed(Duration.zero);
    controller.lock();
    gate.complete();
    expect(await copied, isFalse);
    await clipboard.retryClear();
    expect(access.value, '');
  });
  test('leitura negada em segundo plano é retomada ao voltar', () async {
    await controller.copyToClipboard('segredo', sensitive: true);
    access.denyRead = true;
    controller.lock();
    await clipboard.retryClear();
    expect(access.value, 'segredo');
    access.denyRead = false;
    await clipboard.retryClear();
    expect(access.value, '');
  });
  test(
    'cofre bloqueado não copia valores e descarte limpa senha própria',
    () async {
      await controller.copyToClipboard('segredo', sensitive: true);
      clipboard.dispose();
      await clipboard.retryClear();
      expect(access.value, '');
      controller.lock();
      expect(
        await controller.copyToClipboard('outro', sensitive: true),
        isFalse,
      );
    },
  );
}

class _Clipboard implements ClipboardAccess {
  String value = '';
  bool denyRead = false;
  Completer<void>? pendingWrite;
  @override
  Future<String?> read() async => denyRead ? null : value;
  @override
  Future<void> write(String text) async {
    final pending = pendingWrite;
    pendingWrite = null;
    if (pending != null) await pending.future;
    value = text;
  }
}
