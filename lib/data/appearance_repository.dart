import 'dart:convert';

import 'database.dart';

/// Cor base escolhida para o app: um matiz (0 a 360) e a intensidade
/// (0 = cinza, 1 = como o azul padrão). Fica só no aparelho.
class AppTint {
  const AppTint({required this.hue, this.intensity = 1});

  /// Matiz, de 0 a 360.
  final double hue;
  final double intensity;

  Map<String, Object?> toJson() => {'matiz': hue, 'intensidade': intensity};

  static AppTint? fromJson(Map<String, Object?> j) {
    final hue = j['matiz'];
    final intensity = j['intensidade'];
    if (hue is! num) return null;
    return AppTint(
      hue: hue.toDouble() % 360,
      intensity: intensity is num ? intensity.toDouble() : 1,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is AppTint && other.hue == hue && other.intensity == intensity;

  @override
  int get hashCode => Object.hash(hue, intensity);
}

/// Guarda a cor base do app nos `Settings` (só neste aparelho).
class AppearanceRepository {
  AppearanceRepository(this._db);

  final AppDatabase _db;

  static const _key = 'aparencia.cor';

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
}
