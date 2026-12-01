import 'package:material_ui/material_ui.dart';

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
  });

  final Task task;
  final ValueChanged<bool> onToggle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final now = DateTime.now();
    final done = task.completedAt != null;
    final overdue = isOverdue(task, now);
    final due = dueLabel(task, now);
    final pomodoro = PomodoroScope.read(context);

    final details = <Widget>[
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
      if (task.notes != null) const _Chip(icon: Icons.notes, text: ''),
    ];

    return ListTile(
      onTap: onTap,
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
            Wrap(spacing: 12, runSpacing: 4, children: details),
          TagPills(target: TagTarget.task, itemId: task.id),
        ],
      ),
      trailing: done
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (task.priority == TaskPriority.alta)
                  Icon(
                    Icons.priority_high,
                    color: scheme.error,
                    semanticLabel: 'Prioridade alta',
                  ),
                if (pomodoro != null)
                  IconButton(
                    tooltip: 'Focar nesta task',
                    icon: const Icon(Icons.play_circle_outline),
                    onPressed: () => pomodoro.focusOn(task),
                  ),
              ],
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
          Text(text, style: TextStyle(color: c, fontSize: 12)),
        ],
      ],
    );
  }
}
