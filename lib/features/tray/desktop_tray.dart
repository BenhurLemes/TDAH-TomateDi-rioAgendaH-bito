import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

/// Ícone na bandeja (Linux): fechar a janela só esconde o app, que continua
/// rodando para mandar os avisos. "Sair" no menu do ícone fecha de verdade.
///
/// No Linux não existe agendador de avisos no sistema, então o app precisa
/// estar rodando; a bandeja deixa isso discreto.
class DesktopTray {
  DesktopTray({this.onFirstHide});

  /// Chamado na primeira vez que a janela é escondida (para avisar que o
  /// app continua na bandeja).
  final VoidCallback? onFirstHide;

  TrayIcon? _icon;
  Window? _window;
  Timer? _findWindow;
  bool _quitting = false;
  bool _hidOnce = false;

  /// O ícone apareceu? Se não (painel sem bandeja, erro), fechar a janela
  /// fecha o app como antes.
  bool get active => _icon != null;

  static bool get supported => !kIsWeb && Platform.isLinux;

  /// Liga a bandeja. Não faz nada fora do Linux.
  void start() {
    if (!supported) return;
    try {
      final icon = TrayIcon.create();
      final menu = Menu.create();
      final open = MenuItem.createWithLabelAndType(
        'Abrir TDAH',
        MenuItemType.normal,
      );
      final quit = MenuItem.createWithLabelAndType('Sair', MenuItemType.normal);
      if (icon == null || menu == null || open == null || quit == null) return;
      open.addListener((e) {
        if (e is MenuItemClickedEvent) show();
      });
      quit.addListener((e) {
        if (e is MenuItemClickedEvent) this.quit();
      });
      menu
        ..addItem(open)
        ..addSeparator()
        ..addItem(quit);
      icon
        ..icon = ImageAsset.fromAsset('assets/icon/icone.png')
        ..setTooltip('TDAH')
        ..setContextMenu(menu)
        // No Linux quem abre o menu é o painel, num clique no ícone.
        ..setContextMenuTrigger(ContextMenuTrigger.clicked)
        ..setVisible(true);
      _icon = icon;
    } on Object catch (e) {
      debugPrint('Bandeja indisponível: $e');
      return;
    }
    // A janela pode ainda não existir para o plugin (ex.: app aberto já
    // escondido): procura até achar.
    if (!_attach()) {
      _findWindow = Timer.periodic(const Duration(seconds: 1), (t) {
        if (_attach()) t.cancel();
      });
    }
  }

  Window? _current() {
    final wm = WindowManager.instance;
    final current = wm.getCurrent();
    if (current != null) return current;
    final all = wm.getAll();
    return all.isEmpty ? null : all.first;
  }

  bool _attach() {
    final w = _current();
    if (w == null) return false;
    _window = w;
    w.addListener((event) {
      if (event is! WindowCloseRequestedEvent || _quitting) return;
      // Em vez de fechar, esconde.
      event.request.cancel();
      w.hide();
      if (!_hidOnce) {
        _hidOnce = true;
        onFirstHide?.call();
      }
    });
    return true;
  }

  /// Mostra a janela (menu da bandeja ou clique num aviso).
  void show() {
    final w = _window ?? _current();
    if (w != null) {
      w
        ..show()
        ..focus();
      return;
    }
    // Sem acesso à janela: abrir o app de novo faz o GTK trazer a janela
    // deste (só roda um por vez).
    unawaited(
      Process.start(
        Platform.resolvedExecutable,
        const [],
        mode: ProcessStartMode.detached,
      ).then((_) {}, onError: (Object _) {}),
    );
  }

  void quit() {
    _quitting = true;
    _findWindow?.cancel();
    _icon?.setVisible(false);
    final w = _window ?? _current();
    if (w == null || !w.close()) exit(0);
    // Se a janela não fechar por algum motivo, sai assim mesmo.
    Timer(const Duration(seconds: 2), () => exit(0));
  }

  void dispose() {
    _findWindow?.cancel();
    _icon?.dispose();
    _icon = null;
  }
}
