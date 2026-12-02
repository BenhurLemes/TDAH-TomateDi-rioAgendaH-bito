import 'package:material_ui/material_ui.dart';

import '../../data/database.dart';
import '../../data/task_repository.dart';
import '../../ui/app_theme.dart';
import '../../ui/widgets.dart';
import 'task_editor_sheet.dart';
import 'task_tile.dart';

class TaskListPage extends StatelessWidget {
  const TaskListPage({super.key, required this.repo});

  final TaskRepository repo;

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: TaskFilter.values.length,
      child: Builder(
        builder: (context) {
          return Scaffold(
            appBar: AppBar(
              title: const Text('Tasks'),
              bottom: TabBar(
                tabs: [
                  for (final f in TaskFilter.values)
                    Tab(
                      child: f == TaskFilter.hoje
                          ? _TodayTabLabel(repo: repo)
                          : Text(f.label),
                    ),
                ],
              ),
            ),
            body: Column(
              children: [
                Expanded(
                  child: TabBarView(
                    children: [
                      for (final f in TaskFilter.values)
                        _TaskListView(repo: repo, filter: f),
                    ],
                  ),
                ),
                _QuickAddBar(repo: repo),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _TodayTabLabel extends StatelessWidget {
  const _TodayTabLabel({required this.repo});

  final TaskRepository repo;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<int>(
      stream: repo.watchTodayCount(),
      builder: (context, snap) {
        final n = snap.data ?? 0;
        return Badge(
          isLabelVisible: n > 0,
          label: Text('$n'),
          offset: const Offset(14, -6),
          child: Text(TaskFilter.hoje.label),
        );
      },
    );
  }
}

class _TaskListView extends StatefulWidget {
  const _TaskListView({required this.repo, required this.filter});

  final TaskRepository repo;
  final TaskFilter filter;

  @override
  State<_TaskListView> createState() => _TaskListViewState();
}

class _TaskListViewState extends State<_TaskListView>
    with AutomaticKeepAliveClientMixin {
  late final Stream<List<TaskItem>> _stream = widget.repo.watchItems(
    widget.filter,
  );

  @override
  bool get wantKeepAlive => true;

  void _showUndo(String message, Future<void> Function() undo) {
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      timedSnackBar(
        content: Text(message),
        action: SnackBarAction(label: 'Desfazer', onPressed: undo),
      ),
    );
  }

  Future<void> _toggle(Task task, bool done) async {
    await widget.repo.setDone(task.id, done);
    if (done) {
      _showUndo('Feito! 🎉', () => widget.repo.setDone(task.id, false));
    }
  }

  Future<void> _delete(Task task) async {
    final subtasks = await widget.repo.delete(task.id);
    _showUndo(deletedMessage(subtasks), () => widget.repo.restore(task));
  }

  Future<void> _edit(Task task) async {
    final result = await showTaskEditor(context, widget.repo, task: task);
    if (result == EditorResult.deleted && mounted) {
      _showUndo('Task apagada', () => widget.repo.restore(task));
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return StreamBuilder<List<TaskItem>>(
      stream: _stream,
      builder: (context, snap) {
        if (!snap.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final items = snap.data!;
        if (items.isEmpty) return _EmptyState(filter: widget.filter);
        return ListView.builder(
          padding: const EdgeInsets.fromLTRB(
            Space.lg,
            Space.md,
            Space.lg,
            Space.sm,
          ),
          itemCount: items.length,
          itemBuilder: (context, i) => _TaskBranch(
            key: ValueKey(items[i].task.id),
            repo: widget.repo,
            item: items[i],
            depth: 0,
            onToggle: _toggle,
            onDelete: _delete,
            onEdit: _edit,
          ),
        );
      },
    );
  }
}

/// Texto do "Desfazer" depois de apagar uma task com [subtasks] subtasks.
String deletedMessage(int subtasks) => switch (subtasks) {
  0 => 'Task apagada',
  1 => 'Task e 1 subtask apagadas',
  _ => 'Task e $subtasks subtasks apagadas',
};

/// Uma task da lista e, se aberta, as subtasks dela embaixo (com recuo).
class _TaskBranch extends StatefulWidget {
  const _TaskBranch({
    super.key,
    required this.repo,
    required this.item,
    required this.depth,
    required this.onToggle,
    required this.onDelete,
    required this.onEdit,
  });

  final TaskRepository repo;
  final TaskItem item;
  final int depth;
  final Future<void> Function(Task task, bool done) onToggle;
  final Future<void> Function(Task task) onDelete;
  final Future<void> Function(Task task) onEdit;

  @override
  State<_TaskBranch> createState() => _TaskBranchState();
}

class _TaskBranchState extends State<_TaskBranch> {
  bool _expanded = false;
  Stream<List<TaskItem>>? _subtasks;

  void _toggleExpanded() => setState(() {
    _expanded = !_expanded;
    _subtasks ??= widget.repo.watchSubtasks(widget.item.task.id);
  });

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final task = item.task;
    final tile = Dismissible(
      key: ValueKey(task.id),
      direction: DismissDirection.endToStart,
      background: const DeleteSwipeBackground(),
      onDismissed: (_) => widget.onDelete(task),
      child: Padding(
        padding: EdgeInsets.only(
          left: Space.xl * widget.depth,
          bottom: Space.sm,
        ),
        child: TaskTile(
          task: task,
          // Dentro da mãe não precisa repetir o nome dela.
          parentTitle: widget.depth == 0 ? item.parentTitle : null,
          subtasksDone: item.subtasksDone,
          subtasksTotal: item.subtasksTotal,
          expanded: _expanded,
          onExpand: _toggleExpanded,
          onToggle: (done) => widget.onToggle(task, done),
          onTap: () => widget.onEdit(task),
        ),
      ),
    );
    if (!_expanded || !item.hasSubtasks) return tile;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        tile,
        StreamBuilder<List<TaskItem>>(
          stream: _subtasks,
          builder: (context, snap) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final sub in snap.data ?? const <TaskItem>[])
                _TaskBranch(
                  key: ValueKey(sub.task.id),
                  repo: widget.repo,
                  item: sub,
                  depth: widget.depth + 1,
                  onToggle: widget.onToggle,
                  onDelete: widget.onDelete,
                  onEdit: widget.onEdit,
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.filter});

  final TaskFilter filter;

  @override
  Widget build(BuildContext context) {
    final (icon, title, message) = switch (filter) {
      TaskFilter.hoje => (
        Icons.wb_sunny_outlined,
        'Nada para hoje. Respira!',
        'Escreva embaixo para anotar algo para hoje.',
      ),
      TaskFilter.proximas => (
        Icons.upcoming_outlined,
        'Nenhuma task agendada.',
        'Tasks com data aparecem aqui e na agenda.',
      ),
      TaskFilter.pendentes => (
        Icons.inbox_outlined,
        'Nenhuma task pendente.',
        null,
      ),
      TaskFilter.concluidas => (Icons.done_all, 'Nada concluído ainda.', null),
    };
    return EmptyState(icon: icon, title: title, message: message);
  }
}

/// Barra de criação rápida: digita e Enter. Na aba "Hoje" a task já nasce
/// com a data de hoje. O botão de ajustes abre o editor completo.
class _QuickAddBar extends StatefulWidget {
  const _QuickAddBar({required this.repo});

  final TaskRepository repo;

  @override
  State<_QuickAddBar> createState() => _QuickAddBarState();
}

class _QuickAddBarState extends State<_QuickAddBar> {
  final _controller = TextEditingController();
  final _focus = FocusNode();

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  DateTime? _defaultDue() {
    final tab = DefaultTabController.of(context).index;
    if (TaskFilter.values[tab] != TaskFilter.hoje) return null;
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  Future<void> _add() async {
    final title = _controller.text.trim();
    if (title.isEmpty) return;
    await widget.repo.add(title: title, dueAt: _defaultDue());
    _controller.clear();
    _focus.requestFocus();
  }

  Future<void> _openEditor() async {
    final result = await showTaskEditor(
      context,
      widget.repo,
      initialDue: _defaultDue(),
    );
    if (result == EditorResult.saved) _controller.clear();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            Space.lg,
            Space.md,
            Space.md,
            Space.md,
          ),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _controller,
                  focusNode: _focus,
                  textCapitalization: TextCapitalization.sentences,
                  textInputAction: TextInputAction.done,
                  decoration: InputDecoration(
                    hintText: 'Adicionar task…',
                    prefixIcon: Icon(Icons.add, color: scheme.primary),
                    isDense: true,
                  ),
                  onSubmitted: (_) => _add(),
                ),
              ),
              const SizedBox(width: Space.sm),
              IconButton.filledTonal(
                tooltip: 'Mais detalhes',
                onPressed: _openEditor,
                icon: const Icon(Icons.tune),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
