import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaultsync/src/controller/vault_controller.dart';
import 'package:vaultsync/src/storage/vault_repository.dart';
import 'package:vaultsync/src/sync/sync_controller.dart';
import 'package:vaultsync/src/ui/vault_gate.dart';

void main() {
  testWidgets('primeiro acesso mostra a criação do cofre', (tester) async {
    final repository = VaultRepository();
    final controller = VaultController(repository)
      ..status = VaultStatus.needsSetup;
    final syncController = SyncController(
      repository: repository,
      vaultController: controller,
      client: null,
    );
    addTearDown(controller.dispose);
    addTearDown(syncController.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: VaultGate(controller: controller, syncController: syncController),
      ),
    );

    expect(find.text('Crie seu cofre'), findsOneWidget);
    expect(find.text('Criar cofre criptografado'), findsOneWidget);
  });
}
