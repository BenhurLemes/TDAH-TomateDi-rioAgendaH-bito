import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/appearance_repository.dart';
import '../../ui/app_theme.dart';

/// Cor base do app e claridade pelo horário. Guarda as escolhas no aparelho
/// e avisa o `MaterialApp` para refazer o tema na hora.
///
/// Com a claridade ligada, confere o relógio a cada minuto e só refaz o tema
/// quando a claridade muda de um degrau ([_step]) para outro: a transição de
/// manhã e de tarde fica suave sem redesenhar o app toda hora.
class AppearanceController extends ChangeNotifier {
  AppearanceController(this._repo, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final AppearanceRepository _repo;
  final DateTime Function() _clock;

  /// Degraus da claridade (1/40): cerca de 4 a 5 minutos entre um e outro
  /// durante a transição.
  static const _step = 40;

  AppTint? _tint;
  AppPalette _base = AppPalette.standard;
  DaylightSetting _daylight = DaylightSetting.off;
  double _level = 0;
  AppPalette _palette = AppPalette.standard;
  Timer? _ticker;

  /// Cor escolhida, ou `null` para o azul padrão.
  AppTint? get tint => _tint;

  /// Claridade pelo horário (ligada ou não e quanto clareia).
  DaylightSetting get daylight => _daylight;

  /// Claridade aplicada agora: 0 (escuro da noite) a 1 (claridade máxima).
  double get daylightLevel => _level;

  /// Cor base sem a claridade do horário.
  AppPalette get basePalette => _base;

  /// Cores do tema atual (cor base + claridade da hora).
  AppPalette get palette => _palette;

  /// Tema escuro já com a cor base e a claridade aplicadas.
  ThemeData get theme => _theme ??= buildAppTheme(_palette);
  ThemeData? _theme;

  /// Lê as escolhas salvas (chamar antes de abrir o app).
  Future<void> load() async {
    _daylight = await _repo.loadDaylight();
    _apply(await _repo.load(), force: true);
  }

  /// Mostra a cor na hora, sem salvar (ex.: enquanto arrasta o controle).
  void preview(AppTint? tint) => _apply(tint);

  /// Aplica e salva a cor; `null` volta ao azul padrão.
  Future<void> choose(AppTint? tint) async {
    _apply(tint);
    await _repo.save(tint);
  }

  /// Mostra a claridade na hora, sem salvar.
  void previewDaylight(DaylightSetting setting) {
    _daylight = setting;
    _apply(_tint, force: true);
  }

  /// Liga/desliga ou muda o quanto clareia, e salva.
  Future<void> setDaylight(DaylightSetting setting) async {
    previewDaylight(setting);
    await _repo.saveDaylight(setting);
  }

  /// Confere o relógio de novo (ex.: o app voltou do segundo plano).
  void refresh() => _apply(_tint);

  /// Hora de agora no relógio do aparelho (fixa nos testes).
  DateTime now() => _clock();

  /// Claridade de uma hora qualquer com o ajuste atual (para a prévia).
  double levelAt(DateTime t) =>
      _daylight.enabled ? _daylight.strength * daylightAt(t) : 0;

  double _levelNow() {
    if (!_daylight.enabled) return 0;
    return (levelAt(_clock()) * _step).round() / _step;
  }

  void _apply(AppTint? tint, {bool force = false}) {
    final level = _levelNow();
    if (!force && tint == _tint && level == _level && _theme != null) return;
    if (force || tint != _tint || _theme == null) {
      _base = tint == null
          ? AppPalette.standard
          : AppPalette.tinted(
              hue: tint.hue,
              intensity: tint.intensity,
              depth: tint.depth,
            );
    }
    _tint = tint;
    _level = level;
    _palette = _base.withDaylight(level);
    _theme = null;
    _syncTicker();
    notifyListeners();
  }

  void _syncTicker() {
    if (!_daylight.enabled) {
      _ticker?.cancel();
      _ticker = null;
    } else {
      _ticker ??= Timer.periodic(const Duration(minutes: 1), (_) => refresh());
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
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
