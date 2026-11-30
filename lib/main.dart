import 'package:flutter/widgets.dart';

import 'src/app.dart';
import 'src/autofill/autofill_app.dart';
import 'src/autofill/browser_bridge.dart';
import 'src/sync/supabase_config.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SupabaseConfig.initialize();
  runApp(const VaultSyncApp());
}

// Separate engine: no Supabase client, sync, vault creation or editing.
@pragma('vm:entry-point')
void autofillMain() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const AutofillApp());
}

@pragma('vm:entry-point')
void browserAutofillMain() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(AutofillApp(bridge: BrowserBridge()));
}
