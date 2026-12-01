/// Versão deste app. O CI grava no build (`--dart-define`) o mesmo número da
/// Release do GitHub; fora do CI (ex.: `flutter run`) fica 0 / "dev".
const appBuild = int.fromEnvironment('APP_BUILD');

/// Nome da versão (ex.: "1.0.42").
const appVersion = String.fromEnvironment('APP_VERSION', defaultValue: 'dev');

/// Repositório onde saem as Releases (dono/nome).
const appRepo = String.fromEnvironment(
  'APP_REPO',
  defaultValue: 'BenhurLemes/TDAH-TomateDiarioAgendaHabito',
);
