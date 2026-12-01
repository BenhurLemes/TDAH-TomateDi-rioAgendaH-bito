import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/database.dart';
import '../../data/diary_repository.dart';
import '../../data/tag_repository.dart';
import '../tags/tag_widgets.dart';
import 'diary_editor_page.dart';

/// Lista das entradas do diário, as mais recentes primeiro.
class DiaryPage extends StatefulWidget {
  const DiaryPage({super.key, required this.repo});

  final DiaryRepository repo;

  @override
  State<DiaryPage> createState() => _DiaryPageState();
}

class _DiaryPageState extends State<DiaryPage> {
  final _searchController = TextEditingController();
  bool _searching = false;
  late Stream<List<DiaryEntry>> _stream = widget.repo.watchAll();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _setSearch(String text) =>
      setState(() => _stream = widget.repo.watchAll(search: text));

  void _closeSearch() {
    _searchController.clear();
    setState(() => _searching = false);
    _setSearch('');
  }

  Future<void> _open({int? id}) async {
    final entryId = id ?? await widget.repo.add();
    if (!mounted) return;
    final result = await Navigator.of(context).push<DiaryEditorResult>(
      MaterialPageRoute(
        builder: (_) => DiaryEditorPage(
          repo: widget.repo,
          entryId: entryId,
          isNew: id == null,
        ),
      ),
    );
    if (result is DiaryEntryDeleted && mounted) {
      _showUndo(result.entry);
    }
  }

  Future<void> _delete(DiaryEntry entry) async {
    await widget.repo.delete(entry.id);
    _showUndo(entry);
  }

  void _showUndo(DiaryEntry entry) {
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: const Text('Entrada apagada'),
        action: SnackBarAction(
          label: 'Desfazer',
          onPressed: () => widget.repo.restore(entry),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: _searching
            ? TextField(
                controller: _searchController,
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: 'Buscar no diário…',
                  border: InputBorder.none,
                ),
                onChanged: _setSearch,
              )
            : const Text('Diário'),
        actions: [
          _searching
              ? IconButton(
                  tooltip: 'Fechar busca',
                  onPressed: _closeSearch,
                  icon: const Icon(Icons.close),
                )
              : IconButton(
                  tooltip: 'Buscar',
                  onPressed: () => setState(() => _searching = true),
                  icon: const Icon(Icons.search),
                ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _open(),
        icon: const Icon(Icons.edit_outlined),
        label: const Text('Escrever'),
      ),
      body: StreamBuilder<List<DiaryEntry>>(
        stream: _stream,
        builder: (context, snap) {
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final entries = snap.data!;
          if (entries.isEmpty) {
            return _EmptyState(searching: _searchController.text.isNotEmpty);
          }
          return ListView.builder(
            // Espaço para o botão "Escrever" não cobrir a última entrada.
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
            itemCount: entries.length,
            itemBuilder: (context, i) {
              final entry = entries[i];
              final newMonth =
                  i == 0 ||
                  !_sameMonth(entries[i - 1].writtenAt, entry.writtenAt);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (newMonth) _MonthHeader(date: entry.writtenAt),
                  Dismissible(
                    key: ValueKey(entry.id),
                    direction: DismissDirection.endToStart,
                    background: Container(
                      color: Theme.of(context).colorScheme.errorContainer,
                      alignment: Alignment.centerRight,
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: const Icon(Icons.delete_outline),
                    ),
                    onDismissed: (_) => _delete(entry),
                    child: DiaryEntryCard(
                      entry: entry,
                      onTap: () => _open(id: entry.id),
                    ),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }

  static bool _sameMonth(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month;
}

class _MonthHeader extends StatelessWidget {
  const _MonthHeader({required this.date});

  final DateTime date;

  @override
  Widget build(BuildContext context) {
    final text = DateFormat('MMMM y', 'pt_BR').format(date);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 12, 4, 4),
      child: Text(
        text[0].toUpperCase() + text.substring(1),
        style: Theme.of(context).textTheme.titleSmall
            ?.copyWith(color: Theme.of(context).colorScheme.primary),
      ),
    );
  }
}

/// Cartão de uma entrada: dia grande à esquerda e o começo do texto.
class DiaryEntryCard extends StatelessWidget {
  const DiaryEntryCard({super.key, required this.entry, required this.onTap});

  final DiaryEntry entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final d = entry.writtenAt;
    final body = entry.body.trim();
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 44,
                child: Column(
                  children: [
                    Text('${d.day}', style: theme.textTheme.headlineSmall),
                    Text(
                      DateFormat('EEE', 'pt_BR').format(d).replaceAll('.', ''),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      DateFormat('HH:mm', 'pt_BR').format(d),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      body.isEmpty ? '(em branco)' : body,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: body.isEmpty
                          ? TextStyle(
                              color: colors.onSurfaceVariant,
                              fontStyle: FontStyle.italic,
                            )
                          : null,
                    ),
                    TagPills(
                      target: TagTarget.diary,
                      itemId: entry.id,
                      padding: const EdgeInsets.only(top: 6),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.searching});

  final bool searching;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              searching ? Icons.search_off : Icons.menu_book_outlined,
              size: 48,
              color: color,
            ),
            const SizedBox(height: 12),
            Text(
              searching ? 'Nada encontrado.' : 'Seu diário está vazio.\nToque em "Escrever" para desabafar.',
              textAlign: TextAlign.center,
              style: TextStyle(color: color),
            ),
          ],
        ),
      ),
    );
  }
}
