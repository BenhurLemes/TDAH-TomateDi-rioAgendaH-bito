import 'dart:convert';

import 'database.dart';

/// Cor base escolhida para o app: um matiz (0 a 360), a intensidade
/// (0 = cinza, 1 = como o azul padrão) e a profundidade do destaque
/// (-1 = mais fundo, como azul-marinho; 0 = padrão; 1 = mais claro, como
/// azul-céu). Fica só no aparelho.
class AppTint {
  const AppTint({required this.hue, this.intensity = 1, this.depth = 0});

  /// Matiz, de 0 a 360.
  final double hue;
  final double intensity;

  /// Destaque mais fundo (negativo) ou mais claro (positivo), de -1 a 1.
  final double depth;

  Map<String, Object?> toJson() => {
    'matiz': hue,
    'intensidade': intensity,
    if (depth != 0) 'profundidade': depth,
  };

  static AppTint? fromJson(Map<String, Object?> j) {
    final hue = j['matiz'];
    final intensity = j['intensidade'];
    final depth = j['profundidade'];
    if (hue is! num) return null;
    return AppTint(
      hue: hue.toDouble() % 360,
      intensity: intensity is num ? intensity.toDouble() : 1,
      depth: depth is num ? depth.toDouble().clamp(-1.0, 1.0) : 0,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is AppTint &&
      other.hue == hue &&
      other.intensity == intensity &&
      other.depth == depth;

  @override
  int get hashCode => Object.hash(hue, intensity, depth);
}

/// Claridade pelo horário: o tema clareia de dia e escurece à noite, seguindo
/// o relógio do aparelho. [strength] é o quanto clareia no meio do dia (0 a
/// 1). Fica só no aparelho; desligada por padrão.
class DaylightSetting {
  const DaylightSetting({this.enabled = false, this.strength = 1});

  static const off = DaylightSetting();

  final bool enabled;
  final double strength;

  DaylightSetting copyWith({bool? enabled, double? strength}) =>
      DaylightSetting(
        enabled: enabled ?? this.enabled,
        strength: strength ?? this.strength,
      );

  Map<String, Object?> toJson() => {'ligado': enabled, 'forca': strength};

  static DaylightSetting fromJson(Map<String, Object?> j) {
    final strength = j['forca'];
    return DaylightSetting(
      enabled: j['ligado'] == true,
      strength: strength is num ? strength.toDouble().clamp(0.0, 1.0) : 1,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is DaylightSetting &&
      other.enabled == enabled &&
      other.strength == strength;

  @override
  int get hashCode => Object.hash(enabled, strength);
}

/// Guarda a cor base do app nos `Settings` (só neste aparelho).
class AppearanceRepository {
  AppearanceRepository(this._db);

  final AppDatabase _db;

  static const _key = 'aparencia.cor';
  static const _daylightKey = 'aparencia.claridade';

  /// Cor salva, ou `null` para o azul padrão.
  Future<AppTint?> load() async {
    final raw = await _db.getSetting(_key);
    if (raw == null) return null;
    try {
      return AppTint.fromJson(jsonDecode(raw) as Map<String, Object?>);
    } catch (_) {
      return null;
    }
  }

  /// Salva a cor; `null` volta ao azul padrão.
  Future<void> save(AppTint? tint) =>
      _db.setSetting(_key, tint == null ? null : jsonEncode(tint.toJson()));

  /// Claridade pelo horário salva (desligada se nunca foi mexida).
  Future<DaylightSetting> loadDaylight() async {
    final raw = await _db.getSetting(_daylightKey);
    if (raw == null) return DaylightSetting.off;
    try {
      return DaylightSetting.fromJson(jsonDecode(raw) as Map<String, Object?>);
    } catch (_) {
      return DaylightSetting.off;
    }
  }

  Future<void> saveDaylight(DaylightSetting setting) =>
      _db.setSetting(_daylightKey, jsonEncode(setting.toJson()));
}
