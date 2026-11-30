import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:vaultsync/src/security/password_generator.dart';

void main() {
  test('gera senha com todos os grupos de caracteres', () {
    final password = PasswordGenerator(random: Random(42)).generate(length: 24);

    expect(password, hasLength(24));
    expect(password, matches(RegExp('[a-z]')));
    expect(password, matches(RegExp('[A-Z]')));
    expect(password, matches(RegExp('[0-9]')));
    expect(password, matches(RegExp(r'[!@#$%&*+\-=?]')));
  });
}
