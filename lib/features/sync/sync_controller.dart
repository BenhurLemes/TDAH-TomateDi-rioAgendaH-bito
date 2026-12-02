import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/sync_repository.dart';

/// Decide quando sincronizar e guarda o estado para a tela de ajustes.
///
/// Sincroniza ao abrir o app, ao voltar para ele, ao sair dele, alguns
/// segundos depois de cada mudança e a cada minuto (para pegar o que chegou
/// de outros aparelhos pela nuvem ou pelo Syncthing).
class SyncController extends ChangeNotifier with WidgetsBindingObserver {
  SyncController(this.repo);

  final SyncRepository repo;

  String? folder;

  /// E-mail da conta da nuvem conectada (nulo = fora da nuvem).
  String? cloudEmail;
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

  bool get enabled => folder != null || cloudEmail != null;

  /// O app tem a opção da nuvem (nos testes de pasta, não).
  bool get cloudAvailable => repo.cloud != null;

  Future<void> _loadMode() async {
    folder = await repo.folder();
    cloudEmail = await repo.cloud?.email();
  }

  /// Carrega os ajustes e liga os gatilhos. Chamado uma vez, no `main`.
  Future<void> start() async {
    if (_started) return;
    _started = true;
    await _loadMode();
    lastSyncAt = await repo.lastSyncAt();
    WidgetsBinding.instance.addObserver(this);
    _changes = repo.localChanges().listen((_) => _schedule());
    _periodic = Timer.periodic(interval, (_) => sync());
    notifyListeners();
    unawaited(sync());
  }

  /// Troca a pasta (ou desliga, com `null`) e já sincroniza. Escolher uma
  /// pasta sai da conta da nuvem.
  Future<void> setFolder(String? path) async {
    if (path != null) await repo.cloud?.signOut();
    await repo.setFolder(path);
    await _loadMode();
    error = null;
    lastResult = null;
    notifyListeners();
    await sync();
  }

  /// Entra na conta da nuvem (deixa de usar a pasta) e já sincroniza.
  /// Lança [SyncException] com a mensagem para a tela.
  Future<void> signIn({
    required String url,
    required String apiKey,
    required String email,
    required String password,
    bool remember = true,
  }) async {
    await repo.cloud!.signIn(
      url: url,
      apiKey: apiKey,
      email: email,
      password: password,
      remember: remember,
    );
    await repo.setFolder(null);
    await _loadMode();
    error = null;
    lastResult = null;
    notifyListeners();
    await sync();
  }

  /// Sai da conta da nuvem. Os dados continuam aqui e na nuvem.
  Future<void> signOut() async {
    await repo.cloud?.signOut();
    await _loadMode();
    error = null;
    lastResult = null;
    notifyListeners();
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
      // Sessão vencida: a tela volta a mostrar "Entrar".
      await _loadMode();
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
