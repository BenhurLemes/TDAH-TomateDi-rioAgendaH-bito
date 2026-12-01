import 'package:material_ui/material_ui.dart';

import '../../data/agenda_repository.dart';
import '../agenda/agenda_page.dart';
import '../tasks/task_list_page.dart';

/// Navegação principal: Tasks e Agenda. Barra embaixo no celular, trilho
/// lateral em telas largas (Windows/Linux).
class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.agenda});

  final AgendaRepository agenda;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  static const _destinations = [
    (Icons.check_circle_outline, Icons.check_circle, 'Tasks'),
    (Icons.calendar_month_outlined, Icons.calendar_month, 'Agenda'),
  ];

  @override
  Widget build(BuildContext context) {
    final pages = IndexedStack(
      index: _index,
      children: [
        TaskListPage(repo: widget.agenda.tasks),
        AgendaPage(repo: widget.agenda),
      ],
    );
    void select(int i) => setState(() => _index = i);

    final wide = MediaQuery.sizeOf(context).width >= 840;
    if (wide) {
      return Scaffold(
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: _index,
              onDestinationSelected: select,
              labelType: NavigationRailLabelType.all,
              destinations: [
                for (final (icon, selected, label) in _destinations)
                  NavigationRailDestination(
                    icon: Icon(icon),
                    selectedIcon: Icon(selected),
                    label: Text(label),
                  ),
              ],
            ),
            const VerticalDivider(width: 1),
            Expanded(child: pages),
          ],
        ),
      );
    }
    return Scaffold(
      body: pages,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: select,
        destinations: [
          for (final (icon, selected, label) in _destinations)
            NavigationDestination(
              icon: Icon(icon),
              selectedIcon: Icon(selected),
              label: label,
            ),
        ],
      ),
    );
  }
}
