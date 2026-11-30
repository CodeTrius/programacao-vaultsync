import 'package:flutter/material.dart';

import '../controller/vault_controller.dart';
import '../model/vault_entry.dart';
import '../security/password_generator.dart';

class CredentialEditorDialog extends StatefulWidget {
  const CredentialEditorDialog({
    super.key,
    required this.controller,
    this.entry,
  });

  final VaultController controller;
  final VaultEntry? entry;

  @override
  State<CredentialEditorDialog> createState() => _CredentialEditorDialogState();
}

class _CredentialEditorDialogState extends State<CredentialEditorDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _title;
  late final TextEditingController _username;
  late final TextEditingController _password;
  late final TextEditingController _url;
  late final TextEditingController _notes;
  final _generator = PasswordGenerator();
  bool _obscurePassword = true;
  bool _saving = false;
  bool _lockedOut = false;

  @override
  void initState() {
    super.initState();
    final entry = widget.entry;
    _title = TextEditingController(text: entry?.title);
    _username = TextEditingController(text: entry?.username);
    _password = TextEditingController(text: entry?.password);
    _url = TextEditingController(text: entry?.url);
    _notes = TextEditingController(text: entry?.notes);
    widget.controller.addListener(_onVaultChanged);
  }

  void _onVaultChanged() {
    if (widget.controller.isUnlocked || _lockedOut) return;
    _lockedOut = true;
    _title.clear();
    _username.clear();
    _password.clear();
    _url.clear();
    _notes.clear();
    _obscurePassword = true;
    setState(() {});
    // Remove esta rota específica; não fecha uma tela aberta posteriormente.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final route = ModalRoute.of(context);
      if (route != null && !route.isFirst && route.isActive) {
        Navigator.of(context).removeRoute(route);
      }
    });
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onVaultChanged);
    _title.dispose();
    _username.dispose();
    _password.dispose();
    _url.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_lockedOut || !widget.controller.isUnlocked) return;
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    final saved = await widget.controller.saveEntry(
      existing: widget.entry,
      title: _title.text,
      username: _username.text,
      password: _password.text,
      url: _url.text,
      notes: _notes.text,
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (saved) Navigator.of(context).pop();
  }

  void _generatePassword() {
    if (_lockedOut || !widget.controller.isUnlocked) return;
    setState(() {
      _password.text = _generator.generate();
      _obscurePassword = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_lockedOut || !widget.controller.isUnlocked) {
      return const SizedBox.shrink();
    }
    return AlertDialog(
      title: Text(
        widget.entry == null ? 'Nova credencial' : 'Editar credencial',
      ),
      content: SizedBox(
        width: 520,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: _title,
                  autofocus: true,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: 'Nome',
                    hintText: 'Ex.: E-mail pessoal',
                    prefixIcon: Icon(Icons.label_outline),
                  ),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Informe um nome.'
                      : null,
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: _username,
                  textInputAction: TextInputAction.next,
                  keyboardType: TextInputType.emailAddress,
                  autofillHints: const [AutofillHints.username],
                  decoration: const InputDecoration(
                    labelText: 'Usuário ou e-mail',
                    prefixIcon: Icon(Icons.person_outline),
                  ),
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: _password,
                  obscureText: _obscurePassword,
                  textInputAction: TextInputAction.next,
                  autofillHints: const [AutofillHints.password],
                  decoration: InputDecoration(
                    labelText: 'Senha',
                    prefixIcon: const Icon(Icons.key_rounded),
                    suffixIcon: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          onPressed: _generatePassword,
                          icon: const Icon(Icons.auto_awesome),
                          tooltip: 'Gerar senha forte',
                        ),
                        IconButton(
                          onPressed: () => setState(
                            () => _obscurePassword = !_obscurePassword,
                          ),
                          icon: Icon(
                            _obscurePassword
                                ? Icons.visibility
                                : Icons.visibility_off,
                          ),
                          tooltip: _obscurePassword
                              ? 'Mostrar senha'
                              : 'Ocultar senha',
                        ),
                      ],
                    ),
                  ),
                  validator: (value) => value == null || value.isEmpty
                      ? 'Informe ou gere uma senha.'
                      : null,
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: _url,
                  textInputAction: TextInputAction.next,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(
                    labelText: 'Site',
                    hintText: 'https://exemplo.com',
                    prefixIcon: Icon(Icons.language_rounded),
                  ),
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: _notes,
                  minLines: 3,
                  maxLines: 5,
                  decoration: const InputDecoration(
                    labelText: 'Notas',
                    alignLabelWithHint: true,
                    prefixIcon: Icon(Icons.notes_rounded),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton.icon(
          onPressed: _saving ? null : _save,
          icon: _saving
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.save_outlined),
          label: const Text('Salvar'),
        ),
      ],
    );
  }
}
