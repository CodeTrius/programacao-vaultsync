import 'dart:io';
import 'dart:math';

import 'package:path_provider/path_provider.dart';

import 'vault_repository.dart';

class DeviceIdentityStore {
  DeviceIdentityStore({DirectoryProvider? directoryProvider})
    : _directoryProvider = directoryProvider ?? getApplicationSupportDirectory;

  final DirectoryProvider _directoryProvider;
  final Random _random = Random.secure();

  Future<String> loadOrCreate() async {
    final directory = await _directoryProvider();
    if (!await directory.exists()) await directory.create(recursive: true);
    final file = File('${directory.path}${Platform.pathSeparator}device.id');
    if (await file.exists()) {
      final value = (await file.readAsString()).trim().toLowerCase();
      if (_uuidPattern.hasMatch(value)) return value;
    }

    final value = _newUuidV4();
    await file.writeAsString(value, flush: true);
    return value;
  }

  String _newUuidV4() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
        '${hex.substring(20)}';
  }

  static final _uuidPattern = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
  );
}
