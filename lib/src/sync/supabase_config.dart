import 'package:supabase_flutter/supabase_flutter.dart';

import '../security/secure_auth_storage.dart';

class SupabaseConfig {
  static const authCallbackScheme = 'com.vaultsync.app';
  static const authCallbackHost = 'login-callback';
  static const authCallbackUrl = '$authCallbackScheme://$authCallbackHost';

  static const url = String.fromEnvironment('SUPABASE_URL');
  static const publishableKey = String.fromEnvironment(
    'SUPABASE_PUBLISHABLE_KEY',
  );

  static SupabaseClient? client;
  static String? initializationError;

  static bool get hasBuildConfiguration =>
      url.trim().isNotEmpty && publishableKey.trim().isNotEmpty;

  static Future<void> initialize() async {
    if (!hasBuildConfiguration) return;

    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      initializationError = 'A URL do Supabase é inválida.';
      return;
    }

    try {
      final secureStore = PlatformSecureValueStore();
      await Supabase.initialize(
        url: url,
        publishableKey: publishableKey,
        authOptions: FlutterAuthClientOptions(
          authFlowType: AuthFlowType.pkce,
          // A sessão e o verificador PKCE ficam no armazenamento protegido
          // da plataforma, nunca em SharedPreferences em texto recuperável.
          localStorage: SecureAuthStorage(secureStore),
          pkceAsyncStorage: SecurePkceStorage(secureStore),
          persistSession: true,
          detectSessionInUriPredicate: isAuthCallback,
        ),
      );
      client = Supabase.instance.client;
    } catch (_) {
      initializationError =
          'Não foi possível acessar a sessão protegida de sincronização.';
    }
  }

  static bool isAuthCallback(Uri uri) =>
      uri.scheme == authCallbackScheme && uri.host == authCallbackHost;
}
