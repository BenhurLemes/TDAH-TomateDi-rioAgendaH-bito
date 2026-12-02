import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';

/// Estado vazio padrão: ícone num círculo suave, título e uma dica.
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.message,
  });

  final IconData icon;
  final String title;
  final String? message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(Space.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: scheme.primaryContainer.withValues(alpha: 0.6),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 32, color: scheme.primary),
            ),
            const SizedBox(height: Space.lg),
            Text(
              title,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium,
            ),
            if (message != null) ...[
              const SizedBox(height: Space.sm),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 320),
                child: Text(
                  message!,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Rótulo de seção (ex.: "Dezembro 2026", "Sincronização"): pequeno, em
/// maiúsculas e na cor suave, para separar grupos sem pesar.
class SectionLabel extends StatelessWidget {
  const SectionLabel(
    this.text, {
    super.key,
    this.padding = const EdgeInsets.fromLTRB(
      Space.xs,
      Space.lg,
      Space.xs,
      Space.sm,
    ),
    this.color,
  });

  final String text;
  final EdgeInsets padding;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: padding,
      child: Text(
        text.toUpperCase(),
        style: theme.textTheme.labelMedium?.copyWith(
          color: color ?? theme.colorScheme.onSurfaceVariant,
          fontWeight: FontWeight.w600,
          letterSpacing: 1.1,
        ),
      ),
    );
  }
}

/// Fundo do "arrastar para apagar", com os cantos do cartão.
class DeleteSwipeBackground extends StatelessWidget {
  const DeleteSwipeBackground({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: scheme.errorContainer,
        borderRadius: Radii.card,
      ),
      alignment: Alignment.centerRight,
      padding: const EdgeInsets.symmetric(horizontal: Space.xl),
      child: Icon(Icons.delete_outline, color: scheme.onErrorContainer),
    );
  }
}

/// Aviso rápido (SnackBar) que sempre some sozinho, mesmo com botão
/// ("Desfazer", "Ver"…). Sem `persist: false` o Flutter deixa preso na tela
/// todo aviso que tem botão.
SnackBar timedSnackBar({
  required Widget content,
  SnackBarAction? action,
  Duration duration = const Duration(seconds: 4),
}) {
  return SnackBar(
    content: content,
    action: action,
    duration: duration,
    persist: false,
  );
}

/// Margem de baixo de uma folha (bottom sheet): fica acima do teclado e da
/// barra de navegação do sistema (voltar/home/janelas no Android). Com o
/// teclado aberto, `padding` já vem zerado, então os dois não se somam à toa.
double sheetBottomInset(BuildContext context) =>
    MediaQuery.viewInsetsOf(context).bottom +
    MediaQuery.paddingOf(context).bottom;

/// Soma ao [padding] de uma lista o espaço da barra do sistema embaixo, para o
/// último item não ficar atrás dela (telas abertas por cima da barra de abas).
EdgeInsets withSystemBottom(BuildContext context, EdgeInsets padding) =>
    padding + EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom);
