import 'package:material_ui/material_ui.dart';

import '../../data/appearance_repository.dart';
import '../../ui/app_theme.dart';

/// Cor base do app. Guarda a escolha no aparelho e avisa o `MaterialApp`
/// para refazer o tema na hora.
class AppearanceController extends ChangeNotifier {
  AppearanceController(this._repo);

  final AppearanceRepository _repo;

  AppTint? _tint;
  AppPalette _palette = AppPalette.standard;

  /// Cor escolhida, ou `null` para o azul padrão.
  AppTint? get tint => _tint;

  /// Cores do tema atual.
  AppPalette get palette => _palette;

  /// Tema escuro já com a cor base aplicada.
  ThemeData get theme => _theme ??= buildAppTheme(_palette);
  ThemeData? _theme;

  /// Lê a cor salva (chamar antes de abrir o app).
  Future<void> load() async {
    _apply(await _repo.load());
  }

  /// Mostra a cor na hora, sem salvar (ex.: enquanto arrasta o controle).
  void preview(AppTint? tint) => _apply(tint);

  /// Aplica e salva a cor; `null` volta ao azul padrão.
  Future<void> choose(AppTint? tint) async {
    _apply(tint);
    await _repo.save(tint);
  }

  void _apply(AppTint? tint) {
    if (tint == _tint && _theme != null) return;
    _tint = tint;
    _palette = tint == null
        ? AppPalette.standard
        : AppPalette.tinted(hue: tint.hue, intensity: tint.intensity);
    _theme = null;
    notifyListeners();
  }
}

/// Deixa o [AppearanceController] disponível para os Ajustes (fica acima do
/// `MaterialApp`). Sem ele (em alguns testes), a opção não aparece.
class AppearanceScope extends InheritedWidget {
  const AppearanceScope({
    super.key,
    required this.controller,
    required super.child,
  });

  final AppearanceController controller;

  static AppearanceController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppearanceScope>()?.controller;

  @override
  bool updateShouldNotify(AppearanceScope oldWidget) =>
      controller != oldWidget.controller;
}
