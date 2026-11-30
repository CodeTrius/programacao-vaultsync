import 'package:flutter/material.dart';

import '../controller/vault_controller.dart';
import '../sync/sync_controller.dart';
import 'auth_screens.dart';
import 'vault_home.dart';

class VaultGate extends StatelessWidget {
  const VaultGate({
    super.key,
    required this.controller,
    required this.syncController,
  });

  final VaultController controller;
  final SyncController syncController;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        return switch (controller.status) {
          VaultStatus.loading => const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          ),
          VaultStatus.needsSetup => SetupScreen(controller: controller),
          VaultStatus.locked => UnlockScreen(controller: controller),
          VaultStatus.unlocked => VaultHome(
            controller: controller,
            syncController: syncController,
          ),
        };
      },
    );
  }
}
