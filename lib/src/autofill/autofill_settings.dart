import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class AutofillSettingsPage extends StatefulWidget {
  const AutofillSettingsPage({super.key});

  @override
  State<AutofillSettingsPage> createState() => _AutofillSettingsPageState();
}

class _AutofillSettingsPageState extends State<AutofillSettingsPage>
    with WidgetsBindingObserver {
  static const _channel = MethodChannel('vaultsync/autofill_settings');
  bool _loading = true;
  bool _supported = false;
  bool _enabled = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    try {
      final status = await _channel.invokeMapMethod<String, Object?>('status');
      if (!mounted) return;
      setState(() {
        _supported = status?['supported'] == true;
        _enabled = status?['enabled'] == true;
        _loading = false;
        _error = null;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Não foi possível consultar o Android. Tente novamente.';
        });
      }
    }
  }

  Future<void> _enable() async {
    try {
      await _channel.invokeMethod<void>('enable');
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'Abra as Configurações do Android, '
              'procure Preenchimento automático e selecione VaultSync.',
        );
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Preenchimento automático')),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620),
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            const Icon(Icons.password_rounded, size: 48),
            const SizedBox(height: 20),
            Text(
              _loading
                  ? 'Consultando Android…'
                  : _enabled
                  ? 'VaultSync ativado'
                  : _supported
                  ? 'Ative o VaultSync no Android'
                  : 'Requer Android 12 ou superior e suporte a preenchimento automático.',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 16),
            const Text(
              'Em um login compatível, toque no campo e escolha “Desbloquear VaultSync”. '
              'Desbloqueie com a senha-mestra ou biometria/PIN, selecione a credencial, '
              'confira o aplicativo de destino e confirme o preenchimento.',
            ),
            const SizedBox(height: 16),
            const Text(
              'O sistema só recebe os campos escolhidos após sua confirmação. '
              'O VaultSync não envia o formulário e não salva senhas de outros apps automaticamente. '
              'A seleção usa o cofre já salvo neste aparelho; sincronize no aplicativo principal antes, se necessário.',
            ),
            const SizedBox(height: 16),
            const Text(
              'Em sites, o domínio informado pelo aplicativo não é verificado nesta versão. '
              'Confirme também o aplicativo/navegador que receberá sua senha. '
              'Nunca autorize um destino que você não reconhece.',
            ),
            const SizedBox(height: 16),
            const Text(
              'A compatibilidade depende do app ou navegador. A sugestão aparece no menu '
              'do campo, não necessariamente na barra do teclado. Não há extensão de navegador '
              'nem preenchimento automático no Windows nesta etapa.',
            ),
            const SizedBox(height: 24),
            if (_loading)
              const LinearProgressIndicator()
            else if (_supported && !_enabled)
              FilledButton.icon(
                onPressed: _enable,
                icon: const Icon(Icons.settings_outlined),
                label: const Text('Ativar no Android'),
              ),
            TextButton(
              onPressed: _refresh,
              child: const Text('Verificar ativação'),
            ),
            if (_error != null) Text(_error!),
          ],
        ),
      ),
    ),
  );
}
