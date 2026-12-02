import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/cloud_account.dart';
import '../../data/sync_repository.dart';
import '../../ui/app_theme.dart';
import '../../ui/widgets.dart';
import 'sync_controller.dart';

/// Cartão da nuvem nos Ajustes: entrar, ver a conta e sair.
class CloudCard extends StatelessWidget {
  const CloudCard({super.key, required this.controller});

  final SyncController controller;

  @override
  Widget build(BuildContext context) {
    final email = controller.cloudEmail;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(Space.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                email == null ? Icons.cloud_off_outlined : Icons.cloud_outlined,
              ),
              title: const Text('Nuvem (Supabase)'),
              subtitle: Text(
                email == null ? 'Desconectada' : 'Conectada como $email',
              ),
            ),
            Wrap(
              spacing: Space.sm,
              runSpacing: Space.sm,
              children: [
                if (email == null)
                  FilledButton.icon(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => CloudSignInPage(controller: controller),
                      ),
                    ),
                    icon: const Icon(Icons.login),
                    label: const Text('Entrar'),
                  )
                else
                  TextButton(
                    onPressed: () => _signOut(context),
                    child: const Text('Sair da conta'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _signOut(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Sair da conta da nuvem?'),
        content: const Text(
          'Os dados continuam neste aparelho e na nuvem. Só deixam de ser '
          'trocados com os outros aparelhos.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Sair'),
          ),
        ],
      ),
    );
    if (ok == true) await controller.signOut();
  }
}

/// Passo a passo para criar o projeto grátis no Supabase.
class CloudGuide extends StatelessWidget {
  const CloudGuide({super.key});

  @override
  Widget build(BuildContext context) {
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: const Text('Como criar o projeto Supabase (grátis)'),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      childrenPadding: const EdgeInsets.only(bottom: Space.md),
      children: [
        const Text(
          'Faça só uma vez, no navegador do computador:\n\n'
          '1. Entre em supabase.com e crie a conta (pode ser com o GitHub).\n'
          '2. Clique em "New project": nome "tdah", invente uma senha do '
          'banco (o app não usa), região "South America (São Paulo)", plano '
          'Free. Espere uns 2 minutos.\n'
          '3. No menu da esquerda, abra "SQL Editor", cole o comando abaixo '
          '(botão "Copiar comando SQL") e clique em "Run". Deve aparecer '
          '"Success".\n'
          '4. Em "Authentication" > "Users", clique "Add user" > "Create new '
          'user": seu e-mail e uma senha, com "Auto Confirm User" marcado. '
          'Essa é a conta do app.\n'
          '5. (Recomendado) Em "Authentication" > "Sign In / Providers", '
          'desligue "Allow new users to sign up", para ninguém mais criar '
          'conta no seu projeto.\n'
          '6. Clique em "Connect" no topo (ou "Project Settings" > "API '
          'Keys") e copie o endereço do projeto (Project URL, '
          'https://….supabase.co) e a chave pública ("publishable" ou '
          '"anon"). Nunca use a chave "secret" ou "service_role".\n'
          '7. Aqui no app, toque em "Entrar" e cole o endereço, a chave, o '
          'e-mail e a senha. Repita em cada aparelho.\n\n'
          'O plano grátis pausa o projeto depois de 7 dias sem uso. Se a '
          'sincronização parar, entre no supabase.com e clique em "Restore".\n\n'
          'Já tinha criado o projeto antes dos Quadros? Para os anexos dos '
          'cartões irem para a nuvem, rode também o "comando dos anexos" '
          '(botão abaixo) no SQL Editor, uma vez só.',
        ),
        const SizedBox(height: Space.md),
        OutlinedButton.icon(
          onPressed: () async {
            await Clipboard.setData(
              const ClipboardData(text: supabaseSetupSql),
            );
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Comando SQL copiado.')),
              );
            }
          },
          icon: const Icon(Icons.copy),
          label: const Text('Copiar comando SQL'),
        ),
        const SizedBox(height: Space.sm),
        OutlinedButton.icon(
          onPressed: () async {
            await Clipboard.setData(
              const ClipboardData(text: supabaseAttachmentsSql),
            );
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                timedSnackBar(
                  content: const Text('Comando dos anexos copiado.'),
                ),
              );
            }
          },
          icon: const Icon(Icons.attach_file),
          label: const Text('Copiar comando dos anexos'),
        ),
      ],
    );
  }
}

/// Tela para entrar na conta da nuvem.
class CloudSignInPage extends StatefulWidget {
  const CloudSignInPage({super.key, required this.controller});

  final SyncController controller;

  @override
  State<CloudSignInPage> createState() => _CloudSignInPageState();
}

class _CloudSignInPageState extends State<CloudSignInPage> {
  final _url = TextEditingController();
  final _key = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  bool _showPassword = false;
  bool _remember = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    // Preenche o que já foi usado antes (endereço, chave e e-mail).
    widget.controller.repo.cloud?.savedLogin().then((saved) {
      if (!mounted) return;
      if (_url.text.isEmpty && saved.url != null) _url.text = saved.url!;
      if (_key.text.isEmpty && saved.apiKey != null) {
        _key.text = saved.apiKey!;
      }
      if (_email.text.isEmpty && saved.email != null) {
        _email.text = saved.email!;
      }
      setState(() => _remember = saved.remember);
    });
  }

  @override
  void dispose() {
    _url.dispose();
    _key.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_url.text.trim().isEmpty ||
        _key.text.trim().isEmpty ||
        _email.text.trim().isEmpty ||
        _password.text.isEmpty) {
      setState(() => _error = 'Preencha os quatro campos.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.controller.signIn(
        url: _url.text,
        apiKey: _key.text,
        email: _email.text,
        password: _password.text,
        remember: _remember,
      );
      if (mounted) Navigator.of(context).pop();
    } on SyncException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on Object catch (e) {
      if (mounted) setState(() => _error = 'Erro inesperado: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Entrar na nuvem')),
      body: ListView(
        padding: withSystemBottom(context, const EdgeInsets.all(Space.lg)),
        children: [
          Text(
            'Use o endereço e a chave pública do seu projeto Supabase e o '
            'usuário criado em "Authentication > Users".',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: Space.lg),
          TextField(
            controller: _url,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'Endereço do projeto',
              hintText: 'https://abcdefgh.supabase.co',
            ),
          ),
          const SizedBox(height: Space.md),
          TextField(
            controller: _key,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'Chave pública (publishable ou anon)',
            ),
          ),
          const SizedBox(height: Space.md),
          TextField(
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            decoration: const InputDecoration(labelText: 'E-mail'),
          ),
          const SizedBox(height: Space.md),
          TextField(
            controller: _password,
            obscureText: !_showPassword,
            autocorrect: false,
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(
              labelText: 'Senha',
              suffixIcon: IconButton(
                tooltip: _showPassword ? 'Esconder senha' : 'Mostrar senha',
                onPressed: () => setState(() => _showPassword = !_showPassword),
                icon: Icon(
                  _showPassword ? Icons.visibility_off : Icons.visibility,
                ),
              ),
            ),
          ),
          const SizedBox(height: Space.sm),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _remember,
            onChanged: (v) => setState(() => _remember = v ?? true),
            title: const Text('Manter conectado'),
            subtitle: const Text(
              'Salva tudo neste aparelho, inclusive a senha, e entra sozinho '
              'ao abrir o app. Desmarcado, a conta sai ao fechar o app.',
            ),
          ),
          if (_error case final error?) ...[
            const SizedBox(height: Space.md),
            Text(error, style: TextStyle(color: theme.colorScheme.error)),
          ],
          const SizedBox(height: Space.xl),
          FilledButton(
            onPressed: _busy ? null : _submit,
            child: _busy
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Entrar'),
          ),
          const SizedBox(height: Space.lg),
          const CloudGuide(),
        ],
      ),
    );
  }
}
