import 'package:flutter/material.dart';

import '../sync/sync_controller.dart';

class SyncDialog extends StatefulWidget {
  const SyncDialog({super.key, required this.controller});

  final SyncController controller;

  @override
  State<SyncDialog> createState() => _SyncDialogState();
}

class _SyncDialogState extends State<SyncDialog> {
  final _email = TextEditingController();
  final _accountPassword = TextEditingController();
  bool _obscureAccount = true;

  @override
  void dispose() {
    _email.dispose();
    _accountPassword.dispose();
    super.dispose();
  }

  Future<void> _signIn() async {
    final success = await widget.controller.signIn(
      email: _email.text,
      password: _accountPassword.text,
    );
    if (success && mounted) _accountPassword.clear();
  }

  Future<void> _signUp() async {
    final success = await widget.controller.signUp(
      email: _email.text,
      password: _accountPassword.text,
    );
    if (success && mounted) _accountPassword.clear();
  }

  Future<void> _sync() async {
    await widget.controller.synchronize();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        return AlertDialog(
          icon: const Icon(Icons.cloud_sync_outlined),
          title: const Text('Sincronização segura'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(child: _buildContent(context)),
          ),
          actions: [
            TextButton(
              onPressed: widget.controller.isBusy
                  ? null
                  : () => Navigator.of(context).pop(),
              child: const Text('Fechar'),
            ),
          ],
        );
      },
    );
  }

  Widget _buildContent(BuildContext context) {
    if (!widget.controller.isConfigured) return _buildNotConfigured(context);
    if (!widget.controller.isSignedIn) return _buildAccountForm(context);
    return _buildSyncForm(context);
  }

  Widget _buildNotConfigured(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.controller.configurationError ??
              'O backend ainda não foi informado neste build.',
          style: TextStyle(color: colors.onSurfaceVariant),
        ),
        const SizedBox(height: 18),
        const _Step(
          number: '1',
          text: 'Crie um projeto no Supabase e execute a migration da pasta supabase/migrations.',
        ),
        const _Step(
          number: '2',
          text: 'Copie supabase.example.json para supabase.local.json e preencha URL e publishable key.',
        ),
        const _Step(
          number: '3',
          text: 'Execute o aplicativo passando a configuração no build.',
        ),
        const SizedBox(height: 12),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: colors.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
          ),
          child: const SelectableText(
            'flutter run -d windows --dart-define-from-file=supabase.local.json',
            style: TextStyle(fontFamily: 'monospace'),
          ),
        ),
      ],
    );
  }

  Widget _buildAccountForm(BuildContext context) {
    return AutofillGroup(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Entre com a mesma conta no Android e no Windows. A senha da conta deve ser diferente da senha-mestra.',
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 18),
          TextField(
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.email],
            decoration: const InputDecoration(
              labelText: 'E-mail da conta',
              prefixIcon: Icon(Icons.alternate_email_rounded),
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _accountPassword,
            obscureText: _obscureAccount,
            onSubmitted: (_) => _signIn(),
            autofillHints: const [AutofillHints.password],
            decoration: InputDecoration(
              labelText: 'Senha da conta',
              prefixIcon: const Icon(Icons.password_rounded),
              suffixIcon: IconButton(
                onPressed: () =>
                    setState(() => _obscureAccount = !_obscureAccount),
                icon: Icon(
                  _obscureAccount ? Icons.visibility : Icons.visibility_off,
                ),
                tooltip: _obscureAccount ? 'Mostrar senha' : 'Ocultar senha',
              ),
            ),
          ),
          if (widget.controller.message != null) ...[
            const SizedBox(height: 14),
            _MessageBanner(controller: widget.controller),
          ],
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: widget.controller.isBusy ? null : _signIn,
            icon: widget.controller.isBusy
                ? const SizedBox.square(
                    dimension: 17,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.login_rounded),
            label: const Text('Entrar'),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: widget.controller.isBusy ? null : _signUp,
            child: const Text('Criar conta'),
          ),
          const SizedBox(height: 14),
          Text(
            'A sessão da conta fica no armazenamento protegido do sistema. '
            'Use “Sair da conta” para removê-la deste dispositivo.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSyncForm(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: colors.primaryContainer.withValues(alpha: .45),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              Icon(Icons.verified_user_outlined, color: colors.primary),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Conta conectada'),
                    Text(
                      widget.controller.email ?? '',
                      style: TextStyle(color: colors.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        if (!widget.controller.accountBindingReady) ...[
          Text(widget.controller.accountBindingMessage),
          const SizedBox(height: 12),
          if (widget.controller.needsAccountBinding)
            FilledButton.icon(
              onPressed: widget.controller.isBusy
                  ? null
                  : widget.controller.confirmAccountBinding,
              icon: const Icon(Icons.link_rounded),
              label: const Text('Vincular este cofre à conta acima'),
            ),
          const SizedBox(height: 12),
        ],
        Text(
          'A senha-mestra informada ao desbloquear o cofre será reutilizada '
          'somente enquanto ele permanecer aberto. Ela não é gravada nem '
          'enviada ao Supabase.',
          style: TextStyle(color: colors.onSurfaceVariant, height: 1.4),
        ),
        const SizedBox(height: 10),
        Text(
          'O cofre sincroniza ao ser desbloqueado, após cada alteração e '
          'periodicamente enquanto estiver aberto. O botão abaixo força uma '
          'verificação imediata.',
          style: TextStyle(color: colors.onSurfaceVariant, height: 1.4),
        ),
        if (widget.controller.message != null) ...[
          const SizedBox(height: 14),
          _MessageBanner(controller: widget.controller),
        ],
        const SizedBox(height: 20),
        FilledButton.icon(
          onPressed:
              widget.controller.isBusy || !widget.controller.accountBindingReady
              ? null
              : _sync,
          icon: widget.controller.isBusy
              ? const SizedBox.square(
                  dimension: 17,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.sync_rounded),
          label: const Text('Sincronizar agora'),
        ),
        const SizedBox(height: 8),
        TextButton.icon(
          onPressed: widget.controller.isBusy
              ? null
              : widget.controller.signOut,
          icon: const Icon(Icons.logout_rounded),
          label: const Text('Sair da conta'),
        ),
      ],
    );
  }
}

class _MessageBanner extends StatelessWidget {
  const _MessageBanner({required this.controller});

  final SyncController controller;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final isError = controller.messageIsError;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isError ? colors.errorContainer : colors.secondaryContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        controller.message!,
        style: TextStyle(
          color: isError
              ? colors.onErrorContainer
              : colors.onSecondaryContainer,
        ),
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.number, required this.text});

  final String number;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(radius: 13, child: Text(number)),
          const SizedBox(width: 10),
          Expanded(child: Text(text)),
        ],
      ),
    );
  }
}
