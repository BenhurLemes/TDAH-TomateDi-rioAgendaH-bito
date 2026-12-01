import 'package:material_ui/material_ui.dart';

import 'pomodoro_controller.dart';

/// Deixa o [PomodoroController] disponível para qualquer tela (fica acima
/// do `MaterialApp`, como o `TagScope`). Redesenha quem usa [of] a cada
/// mudança do temporizador; quem só precisa disparar ações usa [read].
class PomodoroScope extends InheritedNotifier<PomodoroController> {
  const PomodoroScope({
    super.key,
    required PomodoroController controller,
    required super.child,
  }) : super(notifier: controller);

  /// Controlador, ouvindo as mudanças (o widget redesenha a cada segundo).
  static PomodoroController? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PomodoroScope>()?.notifier;

  /// Controlador, sem ouvir as mudanças.
  static PomodoroController? read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<PomodoroScope>()?.notifier;
}
