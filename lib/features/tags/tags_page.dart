import 'package:material_ui/material_ui.dart';

import '../../data/tag_repository.dart';
import '../../ui/app_theme.dart';
import '../../ui/widgets.dart';
import 'tag_widgets.dart';

/// Criador de tags: lista, cria, renomeia, troca a cor e apaga.
class TagsPage extends StatelessWidget {
  const TagsPage({super.key, required this.repo});

  final TagRepository repo;

  Future<void> _delete(BuildContext context, TagUsage usage) async {
    final n = usage.count;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Apagar "${usage.tag.name}"?'),
        content: Text(
          n == 0
              ? 'Ela não está em nenhum item.'
              : 'Ela sai de $n ${n == 1 ? 'item' : 'itens'}. '
                    'As tasks e eventos continuam lá.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Apagar'),
          ),
        ],
      ),
    );
    if (ok == true) await repo.delete(usage.tag.id);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Tags')),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: null,
        onPressed: () => showTagDialog(context, repo),
        icon: const Icon(Icons.add),
        label: const Text('Nova tag'),
      ),
      body: StreamBuilder<List<TagUsage>>(
        stream: repo.watchUsage(),
        builder: (context, snap) {
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final items = snap.data!;
          if (items.isEmpty) return const _EmptyState();
          return ListView.builder(
            padding: withSystemBottom(
              context,
              const EdgeInsets.fromLTRB(Space.lg, Space.sm, Space.lg, 96),
            ),
            itemCount: items.length,
            itemBuilder: (context, i) {
              final u = items[i];
              final color = Color(u.tag.color);
              return Card(
                margin: const EdgeInsets.only(bottom: Space.sm),
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  leading: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.22),
                      borderRadius: BorderRadius.circular(Radii.md),
                    ),
                    child: Icon(Icons.sell_outlined, size: 18, color: color),
                  ),
                  title: Text(u.tag.name),
                  subtitle: Text(_usageText(u.count)),
                  onTap: () => showTagDialog(context, repo, tag: u.tag),
                  trailing: IconButton(
                    tooltip: 'Apagar tag',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => _delete(context, u),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }

  static String _usageText(int n) => switch (n) {
    0 => 'Sem uso',
    1 => 'Em 1 item',
    _ => 'Em $n itens',
  };
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    return const EmptyState(
      icon: Icons.sell_outlined,
      title: 'Nenhuma tag ainda.',
      message:
          'Crie tags como "trabalho", "saúde" ou "casa" para marcar tasks, '
          'eventos. (O diário tem as emoções dele.)',
    );
  }
}
