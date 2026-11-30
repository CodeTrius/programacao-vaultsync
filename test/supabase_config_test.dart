import 'package:flutter_test/flutter_test.dart';
import 'package:vaultsync/src/sync/supabase_config.dart';

void main() {
  test('callback de autenticação usa o protocolo exclusivo do VaultSync', () {
    final callback = Uri.parse(SupabaseConfig.authCallbackUrl);

    expect(callback.scheme, 'com.vaultsync.app');
    expect(callback.host, 'login-callback');
    expect(SupabaseConfig.isAuthCallback(callback), isTrue);
    expect(
      SupabaseConfig.isAuthCallback(Uri.parse('https://localhost:3000')),
      isFalse,
    );
  });
}
