import 'package:material_ui/material_ui.dart';

import '../../data/board_repository.dart';
import '../../data/database.dart';
import '../../ui/app_theme.dart';
import '../../ui/widgets.dart';
import 'board_page.dart';
import 'board_widgets.dart';

/// Aba "Quadros": um quadro por projeto, estilo Trello.
class BoardsPage extends StatelessWidget {
  const BoardsPage({super.key, required this.repo});

  final BoardRepository repo;

  Future<void> _newBoard(BuildContext context) async {
    final result = await showBoardDialog(context);
    if (result == null) return;
    final id = await repo.addBoard(result.$1, color: result.$2);
    if (context.mounted) await openBoard(context, repo, id);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Quadros')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _newBoard(context),
        icon: const Icon(Icons.add),
        label: const Text('Novo quadro'),
      ),
      body: StreamBuilder<List<BoardSummary>>(
        stream: repo.watchBoards(),
        builder: (context, snap) {
          final boards = snap.data;
          if (boards == null) return const SizedBox.shrink();
          if (boards.isEmpty) {
            return const EmptyState(
              icon: Icons.view_kanban_outlined,
              title: 'Nenhum quadro ainda.',
              message:
                  'Crie um quadro para cada projeto. Ele já vem com as '
                  'colunas "A fazer", "Fazendo" e "Feito".',
            );
          }
          return LayoutBuilder(
            builder: (context, c) {
              final columns = (c.maxWidth / 340).floor().clamp(1, 4);
              return GridView.builder(
                padding: const EdgeInsets.fromLTRB(
                  Space.lg,
                  Space.sm,
                  Space.lg,
                  96,
                ),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  mainAxisSpacing: Space.md,
                  crossAxisSpacing: Space.md,
                  mainAxisExtent: 128,
                ),
                itemCount: boards.length,
                itemBuilder: (context, i) => _BoardTile(
                  summary: boards[i],
                  onTap: () => openBoard(context, repo, boards[i].board.id),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _BoardTile extends StatelessWidget {
  const _BoardTile({required this.summary, required this.onTap});

  final BoardSummary summary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = Color(summary.board.color);
    final parts = <String>[
      summary.cards == 1 ? '1 cartão' : '${summary.cards} cartões',
      if (summary.withDue > 0)
        summary.withDue == 1 ? '1 com prazo' : '${summary.withDue} com prazo',
    ];
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              height: 56,
              padding: const EdgeInsets.symmetric(horizontal: Space.lg),
              alignment: Alignment.centerLeft,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    color.withValues(alpha: 0.75),
                    color.withValues(alpha: 0.35),
                  ],
                ),
              ),
              child: Text(
                summary.board.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: labelTextColor(color),
                ),
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Space.lg),
                child: Row(
                  children: [
                    Icon(
                      Icons.view_kanban_outlined,
                      size: 18,
                      color: scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: Space.sm),
                    Expanded(
                      child: Text(
                        parts.join(' · '),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    if (summary.overdue > 0)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: Space.sm,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.errorContainer,
                          borderRadius: BorderRadius.circular(Radii.sm),
                        ),
                        child: Text(
                          summary.overdue == 1
                              ? '1 atrasado'
                              : '${summary.overdue} atrasados',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: scheme.onErrorContainer,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Nome e cor de um quadro (novo ou editando). Nulo = cancelou.
Future<(String, int)?> showBoardDialog(BuildContext context, {Board? board}) {
  final name = TextEditingController(text: board?.name ?? '');
  var color = board?.color ?? boardColors[5];
  return showDialog<(String, int)>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        void submit() {
          final v = name.text.trim();
          if (v.isNotEmpty) Navigator.pop(context, (v, color));
        }

        return AlertDialog(
          title: Text(board == null ? 'Novo quadro' : 'Editar quadro'),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: name,
                  autofocus: true,
                  maxLength: 100,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'Nome do projeto',
                    counterText: '',
                  ),
                  onSubmitted: (_) => submit(),
                ),
                const SectionLabel('Cor'),
                ColorChoices(
                  selected: color,
                  onSelected: (c) => setState(() => color = c),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: submit,
              child: Text(board == null ? 'Criar' : 'Salvar'),
            ),
          ],
        );
      },
    ),
  );
}
