import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../controller/vault_controller.dart';
import '../storage/vault_repository.dart';
import 'autofill_flow.dart';
import 'autofill_bridge.dart';

class AutofillApp extends StatefulWidget {
  const AutofillApp({super.key, this.bridge = const AutofillBridge()});
  final AutofillBridge bridge;

  @override
  State<AutofillApp> createState() => _AutofillAppState();
}

class _AutofillAppState extends State<AutofillApp> {
  late final _vault = VaultController(VaultRepository(readOnly: true));
  late final _flow = AutofillFlow(_vault, bridge: widget.bridge)..initialize();

  @override
  void dispose() {
    _flow.dispose();
    _vault.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'Preencher com VaultSync',
    theme: ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorSchemeSeed: const Color(0xFF42D7B6),
    ),
    home: AutofillPage(flow: _flow),
  );
}

class AutofillPage extends StatefulWidget {
  const AutofillPage({super.key, required this.flow});
  final AutofillFlow flow;

  @override
  State<AutofillPage> createState() => _AutofillPageState();
}

class _AutofillPageState extends State<AutofillPage>
    with WidgetsBindingObserver {
  final _search = TextEditingController();
  List<AutofillCandidate> _candidates = const [];
  bool _picking = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.flow.addListener(_changed);
    unawaited(_loadCandidates());
  }

  /// A lista vem do VaultSync destravado, não do cofre deste processo — que
  /// nunca destrava, porque a senha-mestra mora só na janela principal.
  Future<void> _loadCandidates() async {
    final candidates = await widget.flow.bridge.residentCandidates();
    if (mounted) setState(() => _candidates = candidates);
  }

  Future<void> _pick(AutofillCandidate candidate) async {
    if (_picking) return;
    setState(() => _picking = true);
    final ok = await widget.flow.bridge.residentPick(candidate.id);
    if (!mounted) return;
    setState(() => _picking = false);
    if (!ok) await _loadCandidates();
  }

  void _changed() {
    if (!widget.flow.active || !widget.flow.vault.isUnlocked) _search.clear();
  }

  /// Traz o VaultSync principal para a frente, ou o abre se estiver fechado.
  ///
  /// A descoberta de instância única do app principal cuida do resto: uma
  /// segunda cópia encaminha e encerra em vez de abrir outra janela.
  Future<void> _openMainApp() async {
    // Já aberto: basta trazer para a frente. Só abre outro se não houver.
    if (await widget.flow.bridge.focusMainApp()) return;
    try {
      await Process.start(
        Platform.resolvedExecutable,
        const [],
        mode: ProcessStartMode.detached,
      );
    } catch (_) {
      // Sem app para abrir, a mensagem em tela já diz o que fazer.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    widget.flow.foreground = state == AppLifecycleState.resumed;
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      widget.flow.cancel();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.flow.removeListener(_changed);
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.flow,
    builder: (context, _) {
      final flow = widget.flow;
      final vault = flow.vault;
      final target = flow.request;
      final selected = flow.selected;
      final query = _search.text.trim().toLowerCase();
      // No navegador, só o site da página aberta. Uma credencial com URL
      // ausente ou diferente não aparece — é o cadastro que habilita o
      // preenchimento. Sem origem (Android) a lista segue completa.
      final entries = vault.entries
          .where(
            (entry) =>
                flow.accepts(entry) &&
                (target?.browserOrigin == null || flow.matchesOrigin(entry)) &&
                '${entry.title} ${entry.username} ${entry.url}'
                    .toLowerCase()
                    .contains(query),
          )
          .toList();
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) flow.cancel();
        },
        child: Scaffold(
          appBar: AppBar(
            title: const Text('Preencher com VaultSync'),
            leading: IconButton(
              tooltip: 'Cancelar preenchimento',
              onPressed: flow.cancel,
              icon: const Icon(Icons.close),
            ),
          ),
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 620),
                child: flow.loading
                    ? const Center(child: CircularProgressIndicator())
                    : !flow.active
                    ? Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          flow.errorMessage ?? 'Preenchimento encerrado.',
                        ),
                      )
                    : Column(
                        children: [
                          Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  target!.browserOrigin == null
                                      ? 'Aplicativo que receberá a credencial:'
                                      : 'Preenchimento solicitado pelo navegador:',
                                ),
                                Text(
                                  target.appLabel,
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium,
                                ),
                                Text(
                                  target.packageName,
                                  textDirection: TextDirection.ltr,
                                ),
                                if (target.browserOrigin != null) ...[
                                  const SizedBox(height: 8),
                                  const Text('Site que receberá a credencial:'),
                                  Text(
                                    target.browserOrigin!,
                                    textDirection: TextDirection.ltr,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleLarge,
                                  ),
                                  const Text(
                                    'Confira este endereço. Tocar em uma '
                                    'credencial preenche; o formulário não é '
                                    'enviado.',
                                  ),
                                ],
                                if (target.domain != null) ...[
                                  const SizedBox(height: 8),
                                  Text(
                                    'Domínio informado: ${target.domain}',
                                    textDirection: TextDirection.ltr,
                                  ),
                                  const Text(
                                    'Não verificado: não confirmamos que este aplicativo tem '
                                    'autorização para receber a senha desse site.',
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const Divider(height: 1),
                          if (vault.status == VaultStatus.needsSetup)
                            const Expanded(
                              child: Center(
                                child: Padding(
                                  padding: EdgeInsets.all(24),
                                  child: Text(
                                    'Abra o VaultSync e configure ou desbloqueie seu cofre primeiro.',
                                  ),
                                ),
                              ),
                            )
                          else if (!vault.isUnlocked)
                            Expanded(
                              child: ListView(
                                padding: const EdgeInsets.all(24),
                                // Sem senha-mestra aqui: esta janela é um
                                // processo à parte que morre ao responder, e
                                // desbloquear nela deixaria o VaultSync
                                // principal trancado — pedindo a senha de novo
                                // no próximo preenchimento, para sempre.
                                children: _candidates.isNotEmpty
                                    ? [
                                        Text(
                                          'Mais de uma conta cadastrada para '
                                          'este site. Escolha qual preencher:',
                                        ),
                                        const SizedBox(height: 8),
                                        for (final candidate in _candidates)
                                          Card(
                                            child: ListTile(
                                              leading: const Icon(
                                                Icons.person_outline,
                                              ),
                                              title: Text(candidate.title),
                                              subtitle: Text(
                                                candidate.username,
                                              ),
                                              onTap: _picking
                                                  ? null
                                                  : () => _pick(candidate),
                                            ),
                                          ),
                                        if (_picking)
                                          const LinearProgressIndicator(),
                                        const SizedBox(height: 12),
                                        const Text(
                                          'A senha sai do VaultSync destravado '
                                          'somente após a escolha, e vai '
                                          'direto para a aba confirmada acima.',
                                        ),
                                      ]
                                    : [
                                        // Esta janela não sabe o motivo da
                                        // recusa: quem decide é o cofre do
                                        // aplicativo principal, em outro
                                        // processo. Enumerar as causas é
                                        // honesto; afirmar uma seria chute.
                                        const Text(
                                          'O VaultSync não preencheu sozinho.',
                                        ),
                                        const SizedBox(height: 12),
                                        const Text(
                                          'Isso acontece quando o aplicativo '
                                          'está fechado ou trancado, ou quando '
                                          'nenhuma credencial tem o endereço '
                                          'exato deste site.',
                                        ),
                                        const SizedBox(height: 12),
                                        const Text(
                                          'A senha-mestra é digitada apenas na '
                                          'janela principal do VaultSync.',
                                        ),
                                        const SizedBox(height: 20),
                                        FilledButton.icon(
                                          onPressed: _openMainApp,
                                          icon: const Icon(Icons.open_in_new),
                                          label: const Text(
                                            'Abrir o VaultSync',
                                          ),
                                        ),
                                        const SizedBox(height: 12),
                                        const Text(
                                          'Depois de desbloquear, peça o '
                                          'preenchimento novamente no '
                                          'navegador.',
                                        ),
                                      ],
                              ),
                            )
                          else ...[
                            Padding(
                              padding: const EdgeInsets.all(16),
                              child: TextField(
                                controller: _search,
                                onChanged: (_) => setState(() {}),
                                autofillHints: null,
                                enableIMEPersonalizedLearning: false,
                                decoration: const InputDecoration(
                                  labelText: 'Buscar credencial',
                                  prefixIcon: Icon(Icons.search),
                                ),
                              ),
                            ),
                            Expanded(
                              child: entries.isEmpty
                                  ? Center(
                                      child: Padding(
                                        padding: const EdgeInsets.all(24),
                                        child: Text(
                                          target.browserOrigin == null
                                              ? 'Nenhuma credencial compatível. Cadastre ou sincronize no aplicativo principal.'
                                              : 'Nenhuma credencial cadastrada para ${target.browserOrigin}. '
                                                    'Confira o campo URL dessa credencial no aplicativo principal: '
                                                    'o endereço precisa ter exatamente este mesmo host.',
                                        ),
                                      ),
                                    )
                                  : ListView.builder(
                                      itemCount: entries.length,
                                      itemBuilder: (context, index) {
                                        final entry = entries[index];
                                        return ListTile(
                                          leading: flow.matchesOrigin(entry)
                                              ? const Tooltip(
                                                  message:
                                                      'Cadastrada para o site desta página',
                                                  child: Icon(Icons.language),
                                                )
                                              : null,
                                          title: Text(entry.title),
                                          subtitle: Text(
                                            target.browserOrigin == null
                                                ? entry.username
                                                : '${entry.username}\n${entry.url.isEmpty ? "Sem URL cadastrada" : entry.url}',
                                          ),
                                          selected: selected?.id == entry.id,
                                          trailing: selected?.id == entry.id
                                              ? const Icon(Icons.check_circle)
                                              : null,
                                          // Um gesto: escolher já preenche.
                                          onTap: flow.sending
                                              ? null
                                              : () => flow.fill(entry),
                                        );
                                      },
                                    ),
                            ),
                          ],
                        ],
                      ),
              ),
            ),
          ),
        ),
      );
    },
  );
}
