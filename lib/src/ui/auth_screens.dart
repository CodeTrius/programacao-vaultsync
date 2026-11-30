import 'package:flutter/material.dart';

import '../controller/vault_controller.dart';
import 'backup_screen.dart';

class SetupScreen extends StatefulWidget {
  const SetupScreen({super.key, required this.controller});

  final VaultController controller;

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  final _password = TextEditingController();
  final _confirmation = TextEditingController();
  bool _obscure = true;
  String? _localError;

  @override
  void dispose() {
    _password.dispose();
    _confirmation.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() => _localError = null);
    if (_password.text != _confirmation.text) {
      setState(() => _localError = 'As senhas não coincidem.');
      return;
    }
    await widget.controller.createVault(_password.text);
  }

  @override
  Widget build(BuildContext context) {
    return _AuthShell(
      eyebrow: 'PRIMEIRO ACESSO',
      title: 'Crie seu cofre',
      subtitle: 'A senha-mestra protege tudo. Ela nunca é salva e não poderá ser recuperada.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _password,
            obscureText: _obscure,
            autofillHints: const [AutofillHints.newPassword],
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(
              labelText: 'Senha-mestra',
              helperText: 'Mínimo de 12 caracteres; prefira uma frase longa.',
              prefixIcon: const Icon(Icons.key_rounded),
              suffixIcon: IconButton(
                onPressed: () => setState(() => _obscure = !_obscure),
                icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off),
                tooltip: _obscure ? 'Mostrar senha' : 'Ocultar senha',
              ),
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _confirmation,
            obscureText: _obscure,
            autofillHints: const [AutofillHints.newPassword],
            onSubmitted: (_) => _submit(),
            decoration: const InputDecoration(
              labelText: 'Confirmar senha-mestra',
              prefixIcon: Icon(Icons.verified_user_outlined),
            ),
          ),
          if (_localError != null ||
              widget.controller.errorMessage != null) ...[
            const SizedBox(height: 14),
            _ErrorMessage(
              message: _localError ?? widget.controller.errorMessage!,
            ),
          ],
          const SizedBox(height: 22),
          FilledButton.icon(
            onPressed: widget.controller.isBusy ? null : _submit,
            icon: widget.controller.isBusy
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.lock_outline_rounded),
            label: const Padding(
              padding: EdgeInsets.symmetric(vertical: 13),
              child: Text('Criar cofre criptografado'),
            ),
          ),
          const SizedBox(height: 12),
          TextButton.icon(
            onPressed: widget.controller.isBusy
                ? null
                : () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) =>
                          BackupScreen(controller: widget.controller),
                    ),
                  ),
            icon: const Icon(Icons.restore_rounded),
            label: const Text('Já tenho um backup — restaurar'),
          ),
        ],
      ),
    );
  }
}

class UnlockScreen extends StatefulWidget {
  const UnlockScreen({super.key, required this.controller});

  final VaultController controller;

  @override
  State<UnlockScreen> createState() => _UnlockScreenState();
}

class _UnlockScreenState extends State<UnlockScreen> {
  final _password = TextEditingController();
  bool _obscure = true;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final unlocked = await widget.controller.unlock(_password.text);
    if (!unlocked && mounted) {
      _password.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final quickUnlockAvailable =
        widget.controller.quickUnlockSupported &&
        widget.controller.quickUnlockEnabled;
    return _AuthShell(
      eyebrow: 'VAULTSYNC',
      title: 'Seu cofre está bloqueado',
      subtitle: quickUnlockAvailable
          ? 'Confirme sua identidade ou use a senha-mestra.'
          : 'Digite sua senha-mestra para acessar as credenciais.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (quickUnlockAvailable) ...[
            FilledButton.icon(
              onPressed: widget.controller.isBusy
                  ? null
                  : widget.controller.unlockQuickly,
              icon: widget.controller.quickUnlockBusy
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.fingerprint_rounded),
              label: Padding(
                padding: const EdgeInsets.symmetric(vertical: 13),
                child: Text('Usar ${widget.controller.quickUnlockName}'),
              ),
            ),
            const SizedBox(height: 22),
            const Row(
              children: [
                Expanded(child: Divider()),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: 12),
                  child: Text('ou use a senha-mestra'),
                ),
                Expanded(child: Divider()),
              ],
            ),
            const SizedBox(height: 22),
          ],
          TextField(
            controller: _password,
            autofocus: !quickUnlockAvailable,
            obscureText: _obscure,
            autofillHints: const [AutofillHints.password],
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(
              labelText: 'Senha-mestra',
              prefixIcon: const Icon(Icons.key_rounded),
              suffixIcon: IconButton(
                onPressed: () => setState(() => _obscure = !_obscure),
                icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off),
                tooltip: _obscure ? 'Mostrar senha' : 'Ocultar senha',
              ),
            ),
          ),
          if (widget.controller.errorMessage != null) ...[
            const SizedBox(height: 14),
            _ErrorMessage(message: widget.controller.errorMessage!),
          ],
          const SizedBox(height: 22),
          FilledButton.icon(
            onPressed: widget.controller.isBusy ? null : _submit,
            icon: widget.controller.isBusy
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.lock_open_rounded),
            label: const Padding(
              padding: EdgeInsets.symmetric(vertical: 13),
              child: Text('Desbloquear'),
            ),
          ),
        ],
      ),
    );
  }
}

class _AuthShell extends StatelessWidget {
  const _AuthShell({
    required this.eyebrow,
    required this.title,
    required this.subtitle,
    required this.child,
  });

  final String eyebrow;
  final String title;
  final String subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: const Alignment(.25, -.75),
            radius: 1.4,
            colors: [
              colors.primary.withValues(alpha: .17),
              Theme.of(context).scaffoldBackgroundColor,
            ],
          ),
        ),
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 58,
                    height: 58,
                    decoration: BoxDecoration(
                      color: colors.primary,
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Icon(
                      Icons.shield_outlined,
                      color: colors.onPrimary,
                      size: 31,
                    ),
                  ),
                  const SizedBox(height: 26),
                  Text(
                    eyebrow,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: colors.primary,
                      letterSpacing: 1.8,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    title,
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    subtitle,
                    style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                      color: colors.onSurfaceVariant,
                      height: 1.45,
                    ),
                  ),
                  const SizedBox(height: 32),
                  child,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ErrorMessage extends StatelessWidget {
  const _ErrorMessage({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.error;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.error_outline, color: color, size: 19),
        const SizedBox(width: 8),
        Expanded(
          child: Text(message, style: TextStyle(color: color)),
        ),
      ],
    );
  }
}
