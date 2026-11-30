import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'vault_repository.dart';

/// Preferência de bloqueio por inatividade, em texto simples.
///
/// Não é segredo: guarda apenas quantos minutos a sessão pode ficar ociosa.
/// Nada sobre credenciais, sites ou uso passa por aqui — as aprovações de
/// origem vivem só em memória, justamente para não virarem histórico gravado.
class SessionSettingsStore {
  SessionSettingsStore({DirectoryProvider? directoryProvider})
    : _directoryProvider = directoryProvider ?? getApplicationSupportDirectory;

  final DirectoryProvider _directoryProvider;

  static const fileName = 'session.settings';

  /// Zero significa bloqueio automático desligado.
  static const allowedMinutes = <int>[1, 5, 15, 30, 60, 0];

  Future<File> _file() async {
    final directory = await _directoryProvider();
    if (!await directory.exists()) await directory.create(recursive: true);
    return File('${directory.path}${Platform.pathSeparator}$fileName');
  }

  /// Devolve nulo quando não há preferência gravada ou o conteúdo não serve,
  /// para que quem chama decida o padrão em um lugar só.
  Future<Duration?> load() async {
    try {
      final file = await _file();
      if (!await file.exists()) return null;
      final raw = (await file.readAsString()).trim();
      final minutes = int.tryParse(raw);
      if (minutes == null || !allowedMinutes.contains(minutes)) return null;
      return Duration(minutes: minutes);
    } catch (_) {
      // Preferência ilegível não pode impedir o cofre de abrir.
      return null;
    }
  }

  Future<void> save(Duration value) async {
    final minutes = value.inMinutes;
    if (!allowedMinutes.contains(minutes)) return;
    try {
      await (await _file()).writeAsString('$minutes', flush: true);
    } catch (_) {
      // Falhar em gravar só custa o padrão na próxima abertura.
    }
  }
}
