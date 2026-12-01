import 'package:material_ui/material_ui.dart';

import '../../ui/app_theme.dart';

import '../../data/database.dart';
import '../../data/tag_repository.dart';
import '../pomodoro/pomodoro_scope.dart';
import '../tags/tag_widgets.dart';
import 'due_label.dart';

class TaskTile extends StatelessWidget {
  const TaskTile({
    super.key,
    required this.task,
    required this.onToggle,
    required this.onTap,
    this.parentTitle,
    this.subtasksDone = 0,
    this.subtasksTotal = 0,
    this.expanded = false,
    this.onExpand,
  });

  final Task task;
  final ValueChanged<bool> onToggle;
  final VoidCallback onTap;

  /// Nome da task "mãe", mostrado quando a subtask aparece solta na lista.
  final String? parentTitle;

  /// Progresso das subtasks (feitas / total). Total 0 = não tem.
  final int subtasksDone;
  final int subtasksTotal;

  /// Se as subtasks estão abertas embaixo da task.
  final bool expanded;

  /// Abre/fecha as subtasks. Nulo = sem o botão.
  final VoidCallback? onExpand;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final now = DateTime.now();
    final done = task.completedAt != null;
    final overdue = isOverdue(task, now);
    final due = dueLabel(task, now);
    final pomodoro = PomodoroScope.read(context);

    final details = <Widget>[
      if (parentTitle != null)
        _Chip(icon: Icons.subdirectory_arrow_right, text: parentTitle!),
      if (subtasksTotal > 0)
        _Chip(
          icon: Icons.checklist,
          text: '$subtasksDone/$subtasksTotal',
          color: subtasksDone == subtasksTotal ? scheme.primary : null,
        ),
      if (due.isNotEmpty)
        _Chip(
          icon: Icons.event,
          text: overdue ? 'Atrasada · $due' : due,
          color: overdue ? scheme.error : null,
        ),
      if (task.recurrence != null)
        _Chip(icon: Icons.repeat, text: task.recurrence!.describe()),
      if (task.estimatedPomodoros > 0)
        _Chip(
          icon: Icons.timer_outlined,
          text: '${task.completedPomodoros}/${task.estimatedPomodoros}',
        ),
      if (task.notes != null) const _Chip(icon: Icons.notes_rounded, text: ''),
    ];

    final tile = ListTile(
      onTap: onTap,
      contentPadding: const EdgeInsets.fromLTRB(
        Space.xs,
        Space.xs,
        Space.sm,
        Space.xs,
      ),
      minVerticalPadding: Space.sm,
      minLeadingWidth: 0,
      horizontalTitleGap: Space.xs,
      leading: Checkbox(
        value: done,
        onChanged: (v) => onToggle(v ?? false),
        semanticLabel: done ? 'Marcar como pendente' : 'Marcar como feita',
      ),
      title: Text(
        task.title,
        style: done
            ? TextStyle(
                decoration: TextDecoration.lineThrough,
                color: scheme.onSurfaceVariant,
              )
            : null,
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (details.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: Space.xs),
              child: Wrap(
                spacing: Space.md,
                runSpacing: Space.xs,
                children: details,
              ),
            ),
          TagPills(target: TagTarget.task, itemId: task.id),
        ],
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!done) ...[
            if (task.priority == TaskPriority.alta)
              Icon(
                Icons.priority_high,
                color: scheme.error,
                semanticLabel: 'Prioridade alta',
              ),
            if (pomodoro != null)
              IconButton(
                tooltip: 'Focar nesta task',
                icon: Icon(Icons.play_circle_outline, color: scheme.primary),
                onPressed: () => pomodoro.focusOn(task),
              ),
          ],
          if (onExpand != null && subtasksTotal > 0)
            IconButton(
              tooltip: expanded ? 'Esconder subtasks' : 'Mostrar subtasks',
              icon: Icon(expanded ? Icons.expand_less : Icons.expand_more),
              onPressed: onExpand,
            ),
        ],
      ),
    );

    // Cartão com uma faixa à esquerda: vermelho suave se a prioridade é
    // alta, azul se é uma subtask aberta embaixo da mãe.
    final accent = !done && task.priority == TaskPriority.alta
        ? scheme.error
        : null;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      color: done ? scheme.surfaceContainerLow : null,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: accent == null
              ? null
              : Border(left: BorderSide(color: accent, width: 4)),
        ),
        child: tile,
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.icon, required this.text, this.color});

  final IconData icon;
  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? Theme.of(context).colorScheme.onSurfaceVariant;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: c),
        if (text.isNotEmpty) ...[
          const SizedBox(width: 4),
          Text(
            text,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(color: c),
          ),
        ],
      ],
    );
  }
}
