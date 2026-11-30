import 'dart:math';

class PasswordGenerator {
  PasswordGenerator({Random? random}) : _random = random ?? Random.secure();

  static const _lowercase = 'abcdefghijkmnopqrstuvwxyz';
  static const _uppercase = 'ABCDEFGHJKLMNPQRSTUVWXYZ';
  static const _digits = '23456789';
  static const _symbols = '!@#\$%&*+-=?';

  final Random _random;

  String generate({int length = 20}) {
    if (length < 12 || length > 128) {
      throw ArgumentError.value(length, 'length', 'Use entre 12 e 128.');
    }

    final groups = [_lowercase, _uppercase, _digits, _symbols];
    final characters = <String>[
      for (final group in groups) group[_random.nextInt(group.length)],
    ];
    final all = groups.join();
    while (characters.length < length) {
      characters.add(all[_random.nextInt(all.length)]);
    }

    for (var index = characters.length - 1; index > 0; index--) {
      final swapIndex = _random.nextInt(index + 1);
      final value = characters[index];
      characters[index] = characters[swapIndex];
      characters[swapIndex] = value;
    }
    return characters.join();
  }
}
