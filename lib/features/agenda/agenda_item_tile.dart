import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/agenda_repository.dart';
import '../../data/database.dart';
import '../../data/tag_repository.dart';
import '../tags/tag_widgets.dart';

/// Cor de um item no calendário: a do evento; tasks usam a cor do tema.
Color itemColor(BuildContext context, AgendaItem item) {
  final scheme = Theme.of(context).colorScheme;
  return switch (item) {
    EventOccurrence(:final event) => Color(event.color),
    TaskOccurrence(:final task) when task.priority == TaskPriority.alta =>
      scheme.error,
    TaskOccurrence() => scheme.tertiary,
  };
}

/// Linha de um evento ou task na lista do dia/semana.
class AgendaItemTile extends StatelessWidget {
  const AgendaItemTile({
    super.key,
    required this.item,
    required this.onTap,
    this.onToggle,
  });

  final AgendaItem item;
  final VoidCallback onTap;
  final ValueChanged<bool>? onToggle;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hm = DateFormat.Hm('pt_BR');

    final String when;
    final List<Widget> extras = [];
    Widget leading;

    switch (item) {
      case final EventOccurrence e:
        when = e.allDay
            ? 'Dia inteiro'
            : '${hm.format(e.start)} – ${hm.format(e.end)}';
        leading = Container(
          width: 6,
          height: 36,
          margin: const EdgeInsets.symmetric(horizontal: 17),
          decoration: BoxDecoration(
            color: itemColor(context, e),
            borderRadius: BorderRadius.circular(3),
          ),
        );
        if (e.repeats) {
          extras.add(
            Icon(
              Icons.repeat,
              size: 18,
              color: scheme.onSurfaceVariant,
              semanticLabel: 'Repete',
            ),
          );
        }
      case final TaskOccurrence t:
        when = [
          if (!t.allDay) hm.format(t.start),
          if (t.projected) 'Task da rotina (prevista)' else 'Task',
        ].join(' · ');
        leading = t.projected
            ? Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Icon(
                  Icons.event_repeat,
                  color: scheme.onSurfaceVariant,
                  semanticLabel: 'Prevista',
                ),
              )
            : Checkbox(
                value: t.done,
                onChanged: onToggle == null
                    ? null
                    : (v) => onToggle!(v ?? false),
                semanticLabel: t.done
                    ? 'Marcar como pendente'
                    : 'Marcar como feita',
              );
        if (t.task.recurrence != null && !t.projected) {
          extras.add(
            Icon(
              Icons.repeat,
              size: 18,
              color: scheme.onSurfaceVariant,
              semanticLabel: 'Rotina',
            ),
          );
        }
        if (t.task.priority == TaskPriority.alta && !t.done) {
          extras.add(
            Icon(
              Icons.priority_high,
              size: 18,
              color: scheme.error,
              semanticLabel: 'Prioridade alta',
            ),
          );
        }
    }

    final faded =
        (item is TaskOccurrence) &&
        ((item as TaskOccurrence).done || (item as TaskOccurrence).projected);

    return ListTile(
      onTap: onTap,
      leading: leading,
      minLeadingWidth: 40,
      title: Text(
        item.title,
        style: TextStyle(
          decoration: item is TaskOccurrence && (item as TaskOccurrence).done
              ? TextDecoration.lineThrough
              : null,
          color: faded ? scheme.onSurfaceVariant : null,
        ),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(when),
          switch (item) {
            EventOccurrence(:final event) => TagPills(
              target: TagTarget.event,
              itemId: event.id,
            ),
            TaskOccurrence(:final task) => TagPills(
              target: TagTarget.task,
              itemId: task.id,
            ),
          },
        ],
      ),
      trailing: extras.isEmpty
          ? null
          : Row(mainAxisSize: MainAxisSize.min, children: extras),
    );
  }
}
