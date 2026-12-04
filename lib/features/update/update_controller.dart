import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'app_version.dart';
import 'update_checker.dart';
import 'update_installer.dart';

enum UpdateStatus {
  /// Ainda não procurou.
  idle,
  checking,
  upToDate,

  /// Tem versão nova em [UpdateController.release].
  available,

  /// Baixando e instalando (no Windows/Linux o app fecha e abre sozinho).
  downloading,
  error,
}

/// Procura versões novas no GitHub e instala.
///
/// Ao abrir o app (e a cada 6 horas, para quem deixa na bandeja) procura em
/// silêncio; quando acha uma versão que ainda não tinha avisado, manda em
/// [found] para a tela mostrar um recado.
class UpdateController extends ChangeNotifier {
  UpdateController({
    required this.checker,
    required this.installer,
    this.currentBuild = appBuild,
  });

  final UpdateChecker checker;
  final UpdateInstaller installer;

  /// Build deste app (0 = feito fora do CI).
  final int currentBuild;

  UpdateStatus _status = UpdateStatus.idle;
  UpdateStatus get status => _status;

  AppRelease? _release;
  AppRelease? get release => _release;

  double? _progress;

  /// De 0 a 1 enquanto baixa (nulo se não dá para saber).
  double? get progress => _progress;

  String? _error;
  String? get error => _error;

  bool get busy =>
      _status == UpdateStatus.checking || _status == UpdateStatus.downloading;

  final _found = StreamController<AppRelease>.broadcast();

  /// Versão nova encontrada (uma vez por versão).
  Stream<AppRelease> get found => _found.stream;
  int _announced = 0;

  Timer? _timer;

  /// Procura agora e depois de tempos em tempos. Só em versões do CI: num
  /// `flutter run` não faz sentido trocar pelo app publicado.
  ///
  /// Antes, confere se a última troca de arquivos falhou e mostra o motivo.
  Future<void> start({Duration every = const Duration(hours: 6)}) async {
    final failure = await installer.takeLastFailure();
    if (failure != null) {
      _fail(failure);
    }
    if (currentBuild == 0) return;
    // Com falha na tela, espera a pessoa tocar em "Procurar atualização".
    if (failure == null) unawaited(check());
    _timer = Timer.periodic(every, (_) {
      if (!busy) unawaited(check());
    });
  }

  Future<void> check() async {
    if (busy) return;
    _set(UpdateStatus.checking);
    try {
      final r = await checker.latest();
      if (r != null && r.build > currentBuild) {
        _release = r;
        _set(UpdateStatus.available);
        if (r.build > _announced) {
          _announced = r.build;
          _found.add(r);
        }
      } else {
        _release = null;
        _set(UpdateStatus.upToDate);
      }
    } on Object catch (e) {
      _fail(
        'Não deu para procurar atualização: '
        '${UpdateChecker.describeError(e)}.',
      );
    }
  }

  Future<void> install() async {
    final r = _release;
    if (r == null || busy) return;
    _progress = null;
    _set(UpdateStatus.downloading);
    try {
      await installer.install(r, (p) {
        _progress = p;
        notifyListeners();
      });
      // Android: o instalador do sistema abriu por cima do app. Se a pessoa
      // cancelar, o botão continua ali.
      _set(UpdateStatus.available);
    } on UpdateException catch (e) {
      _fail(e.message);
    } on Object {
      _fail('A atualização falhou. Tente de novo.');
    }
  }

  void _fail(String message) {
    _error = message;
    _set(UpdateStatus.error);
  }

  void _set(UpdateStatus s) {
    _status = s;
    if (s != UpdateStatus.error) _error = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    unawaited(_found.close());
    super.dispose();
  }
}
