import 'dart:io';

/// Abrir o app junto com o computador (Linux), já escondido na bandeja.
///
/// Usa o padrão do freedesktop: um arquivo `.desktop` em
/// `~/.config/autostart/`, que o KDE, o GNOME e os outros leem ao entrar na
/// sessão. Ligar = criar o arquivo; desligar = apagar.
class Autostart {
  Autostart({Directory? dir, String? executable})
    : dir = dir ?? _defaultDir(),
      executable = executable ?? Platform.resolvedExecutable;

  /// Pasta `autostart` (nula se não der para descobrir a pasta do usuário).
  final Directory? dir;
  final String executable;

  static const fileName = 'io.github.benhurlemes.tdah_app.desktop';

  /// Argumento que faz o app começar só com o ícone na bandeja.
  static const hiddenArg = '--bandeja';

  static Directory? _defaultDir() {
    final env = Platform.environment;
    final config = env['XDG_CONFIG_HOME'];
    if (config != null && config.isNotEmpty) {
      return Directory('$config/autostart');
    }
    final home = env['HOME'];
    if (home == null || home.isEmpty) return null;
    return Directory('$home/.config/autostart');
  }

  File? get _file => dir == null ? null : File('${dir!.path}/$fileName');

  bool get available => dir != null;

  Future<bool> isEnabled() async => await _file?.exists() ?? false;

  Future<void> setEnabled(bool on) async {
    final file = _file;
    if (file == null) return;
    if (!on) {
      if (await file.exists()) await file.delete();
      return;
    }
    await file.parent.create(recursive: true);
    // Caminho entre aspas: pode ter espaço.
    final exec = '"${executable.replaceAll('"', r'\"')}" $hiddenArg';
    await file.writeAsString(
      '[Desktop Entry]\n'
      'Type=Application\n'
      'Name=TDAH\n'
      'Comment=Abre o TDAH na bandeja para mandar os avisos\n'
      'Exec=$exec\n'
      'Terminal=false\n'
      'X-GNOME-Autostart-enabled=true\n',
    );
  }
}
