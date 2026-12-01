import 'package:material_ui/material_ui.dart';

import '../../data/tag_repository.dart';

/// Deixa o [TagRepository] disponível para qualquer tela, editor ou folha
/// (fica acima do `MaterialApp`). Sem ele (em alguns testes), as partes de
/// tags simplesmente não aparecem.
class TagScope extends InheritedWidget {
  const TagScope({super.key, required this.repo, required super.child});

  final TagRepository repo;

  static TagRepository? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TagScope>()?.repo;

  @override
  bool updateShouldNotify(TagScope oldWidget) => repo != oldWidget.repo;
}
