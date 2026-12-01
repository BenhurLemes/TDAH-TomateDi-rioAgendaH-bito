import 'package:intl/intl.dart';

import '../../data/database.dart';

/// Texto curto da data de uma task: "Hoje", "Amanhã 14:30", "Atrasada · ontem"...
String dueLabel(Task task, DateTime now) {
  final due = task.dueAt;
  if (due == null) return '';
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(due.year, due.month, due.day);
  final diff = day.difference(today).inDays;

  final String dayText;
  if (diff == 0) {
    dayText = 'Hoje';
  } else if (diff == 1) {
    dayText = 'Amanhã';
  } else if (diff == -1) {
    dayText = 'Ontem';
  } else if (day.year == today.year) {
    dayText = DateFormat("EEE, d 'de' MMM", 'pt_BR').format(due);
  } else {
    dayText = DateFormat('d/M/y', 'pt_BR').format(due);
  }
  if (!task.dueHasTime) return dayText;
  return '$dayText ${DateFormat.Hm('pt_BR').format(due)}';
}

/// Atrasada = pendente e o prazo já passou.
bool isOverdue(Task task, DateTime now) {
  final due = task.dueAt;
  if (due == null || task.completedAt != null) return false;
  if (task.dueHasTime) return due.isBefore(now);
  return due.isBefore(DateTime(now.year, now.month, now.day));
}
