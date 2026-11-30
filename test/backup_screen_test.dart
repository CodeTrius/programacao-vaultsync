import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaultsync/src/backup/backup_file_access.dart';
import 'package:vaultsync/src/backup/vault_backup.dart';
import 'package:vaultsync/src/controller/vault_controller.dart';
import 'package:vaultsync/src/model/vault_entry.dart';
import 'package:vaultsync/src/storage/vault_repository.dart';
import 'package:vaultsync/src/ui/backup_screen.dart';

void main() {
  Future<void> showScreen(
    WidgetTester tester,
    _UiController controller,
    _Files files,
  ) async {
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: BackupScreen(controller: controller, fileAccess: files),
      ),
    );
  }

  testWidgets('cancelar seleção não valida nem importa', (tester) async {
    final controller = _UiController();
    await showScreen(tester, controller, _Files());
    await tester.tap(find.text('Escolher arquivo de backup'));
    await tester.pumpAndSettle();
    expect(controller.validations, 0);
    expect(controller.confirmed, isFalse);
    expect(find.text('Confirmar restauração'), findsNothing);
  });

  testWidgets('prévia não mostra senha e só importa após confirmação', (
    tester,
  ) async {
    final controller = _UiController();
    await showScreen(tester, controller, _Files(hasSelection: true));
    await tester.tap(find.text('Escolher arquivo de backup'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'senha-do-backup');
    await tester.tap(find.text('Validar e ver prévia'));
    await tester.pumpAndSettle();

    expect(find.text('Conta da prévia'), findsOneWidget);
    expect(find.text('segredo-nunca-mostrar'), findsNothing);
    expect(controller.confirmed, isFalse);
    await tester.tap(find.text('Confirmar restauração'));
    await tester.pumpAndSettle();
    expect(controller.confirmed, isTrue);
    expect(find.byKey(const Key('backup_message')), findsOneWidget);
  });

  testWidgets('cancelamento de salvar não é informado como sucesso', (
    tester,
  ) async {
    final controller = _UiController();
    final files = _Files();
    await showScreen(tester, controller, files);
    await tester.tap(find.text('Exportar backup criptografado'));
    await tester.pumpAndSettle();
    expect(files.savedBytes, [1, 2, 3]);
    expect(
      find.text('Exportação cancelada. Nenhum backup foi salvo.'),
      findsOneWidget,
    );
  });
}

class _Files implements BackupFileAccess {
  _Files({this.hasSelection = false});
  final bool hasSelection;
  Uint8List? savedBytes;
  @override
  Future<SelectedBackup?> pick() async => hasSelection
      ? SelectedBackup(
          name: 'teste.vaultsync',
          bytes: Uint8List.fromList([1, 2, 3]),
        )
      : null;
  @override
  Future<bool> save(Uint8List bytes) async {
    savedBytes = bytes;
    return false;
  }
}

// Testa a ligação da interface; os testes de serviço usam criptografia real.
class _UiController extends VaultController {
  _UiController() : super(VaultRepository()) {
    status = VaultStatus.unlocked;
  }
  int validations = 0;
  bool confirmed = false;
  BackupPreview? _preview;
  @override
  BackupPreview? get backupPreview => _preview;
  @override
  Future<Uint8List?> exportEncryptedBackup() async =>
      Uint8List.fromList([1, 2, 3]);
  @override
  Future<bool> prepareBackupRestore(Uint8List bytes, String password) async {
    validations++;
    _preview = BackupPreview(
      totalCount: 1,
      skippedCount: 0,
      snapshotAt: DateTime.utc(2026, 9, 4),
      createsVault: false,
      additions: [
        VaultEntry(
          id: 'preview',
          title: 'Conta da prévia',
          username: 'exemplo',
          password: 'segredo-nunca-mostrar',
          url: '',
          notes: '',
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
        ),
      ],
    );
    notifyListeners();
    return true;
  }

  @override
  Future<bool> restorePreparedBackup() async {
    confirmed = true;
    _preview = null;
    notifyListeners();
    return true;
  }

  @override
  void discardBackupPreview({bool notify = true}) {
    _preview = null;
    if (notify) notifyListeners();
  }
}
