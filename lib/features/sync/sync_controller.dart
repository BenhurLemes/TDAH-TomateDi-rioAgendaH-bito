import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/sync_repository.dart';

/// Decide quando sincronizar e guarda o estado para a tela de ajustes.
///
/// Sincroniza ao abrir o app, ao voltar para ele, ao sair dele, alguns
/// segundos depois de cada mudança e a cada minuto (para pegar o que chegou
/// de outros aparelhos pelo Syncthing).
class SyncController extends ChangeNotifier with WidgetsBindingObserver {
  SyncController(this.repo);

  final SyncRepository repo;

  String? folder;
  bool syncing = false;
  DateTime? lastSyncAt;
  String? error;
  SyncResult? lastResult;

  Timer? _debounce;
  Timer? _periodic;
  StreamSubscription<void>? _changes;
  bool _again = false;
  bool _started = false;

  static const debounce = Duration(seconds: 3);
  static const interval = Duration(minutes: 1);

  bool get enabled => folder != null;

  /// Carrega os ajustes e liga os gatilhos. Chamado uma vez, no `main`.
  Future<void> start() async {
    if (_started) return;
    _started = true;
    folder = await repo.folder();
    lastSyncAt = await repo.lastSyncAt();
    WidgetsBinding.instance.addObserver(this);
    _changes = repo.localChanges().listen((_) => _schedule());
    _periodic = Timer.periodic(interval, (_) => sync());
    notifyListeners();
    unawaited(sync());
  }

  /// Troca a pasta (ou desliga, com `null`) e já sincroniza.
  Future<void> setFolder(String? path) async {
    await repo.setFolder(path);
    folder = await repo.folder();
    error = null;
    lastResult = null;
    notifyListeners();
    await sync();
  }

  void _schedule() {
    if (!enabled) return;
    _debounce?.cancel();
    _debounce = Timer(debounce, sync);
  }

  Future<void> sync() async {
    if (!enabled) return;
    if (syncing) {
      _again = true;
      return;
    }
    syncing = true;
    error = null;
    notifyListeners();
    try {
      lastResult = await repo.syncNow();
      lastSyncAt = await repo.lastSyncAt();
    } on SyncException catch (e) {
      error = e.message;
    } on Object catch (e) {
      error = 'Erro inesperado: $e';
    } finally {
      syncing = false;
      notifyListeners();
    }
    if (_again) {
      _again = false;
      await sync();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed ||
        state == AppLifecycleState.paused) {
      unawaited(sync());
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _periodic?.cancel();
    _changes?.cancel();
    if (_started) WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
