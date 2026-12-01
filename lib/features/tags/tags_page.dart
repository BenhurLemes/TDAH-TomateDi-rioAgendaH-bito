import 'package:material_ui/material_ui.dart';

import '../../data/tag_repository.dart';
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
                    'As tasks, eventos e entradas continuam lá.',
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
            padding: const EdgeInsets.only(bottom: 96),
            itemCount: items.length,
            itemBuilder: (context, i) {
              final u = items[i];
              return ListTile(
                leading: CircleAvatar(
                  radius: 12,
                  backgroundColor: Color(u.tag.color),
                ),
                title: Text(u.tag.name),
                subtitle: Text(_usageText(u.count)),
                onTap: () => showTagDialog(context, repo, tag: u.tag),
                trailing: IconButton(
                  tooltip: 'Apagar tag',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => _delete(context, u),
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
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.sell_outlined, size: 48, color: color),
            const SizedBox(height: 12),
            Text(
              'Nenhuma tag ainda.\nCrie tags como "trabalho", "saúde" ou '
              '"casa" para marcar tasks, eventos e o diário.',
              textAlign: TextAlign.center,
              style: TextStyle(color: color),
            ),
          ],
        ),
      ),
    );
  }
}
