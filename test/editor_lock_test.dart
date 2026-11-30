import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaultsync/src/controller/vault_controller.dart';
import 'package:vaultsync/src/model/vault_entry.dart';
import 'package:vaultsync/src/storage/vault_repository.dart';
import 'package:vaultsync/src/sync/sync_controller.dart';
import 'package:vaultsync/src/ui/credential_editor.dart';
import 'package:vaultsync/src/ui/vault_gate.dart';

void main() {
  for (final reveal in [false, true]) {
    testWidgets('bloqueio limpa e fecha editor (senha revelada: $reveal)', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1000, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repository = VaultRepository();
      final controller = _Controller(repository);
      final sync = SyncController(
        repository: repository,
        vaultController: controller,
        client: null,
      );
      addTearDown(controller.dispose);
      addTearDown(sync.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: VaultGate(controller: controller, syncController: sync),
        ),
      );
      await tester.tap(find.text('Conta fictícia'));
      await tester.pumpAndSettle();
      final password = tester
          .widgetList<TextFormField>(find.byType(TextFormField))
          .firstWhere((field) => field.controller?.text == 'segredo-do-teste')
          .controller!;
      if (reveal) {
        await tester.tap(find.byTooltip('Mostrar senha'));
        await tester.pump();
      }
      controller.lock();
      expect(password.text, isEmpty); // Limpa antes do próximo frame.
      await tester.pumpAndSettle();
      expect(find.byType(CredentialEditorDialog), findsNothing);
      expect(find.text('Seu cofre está bloqueado'), findsOneWidget);
      expect(
        find.byTooltip('Mostrar senha').evaluate().length,
        1,
      ); // Só o campo de login.
      expect(find.text('segredo-do-teste'), findsNothing);
    });
  }
}

class _Controller extends VaultController {
  _Controller(super.repository) {
    status = VaultStatus.unlocked;
  }
  @override
  List<VaultEntry> get entries => isUnlocked
      ? [
          VaultEntry(
            id: 'entry',
            title: 'Conta fictícia',
            username: 'teste',
            password: 'segredo-do-teste',
            url: '',
            notes: '',
            createdAt: DateTime.utc(2026),
            updatedAt: DateTime.utc(2026),
          ),
        ]
      : [];
}
