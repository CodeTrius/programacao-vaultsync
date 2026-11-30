package app.vaultsync.vaultsync

import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.view.autofill.AutofillManager

class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vaultsync/autofill_settings")
            .setMethodCallHandler { call, result ->
                val manager = if (Build.VERSION.SDK_INT >= 31) {
                    getSystemService(AutofillManager::class.java)
                } else null
                when (call.method) {
                    "status" -> result.success(mapOf(
                        "supported" to (manager?.isAutofillSupported == true),
                        "enabled" to (manager?.hasEnabledAutofillServices() == true),
                    ))
                    "enable" -> {
                        if (manager?.isAutofillSupported != true) {
                            result.error("unavailable", "Requer Android 12 ou superior.", null)
                        } else {
                            try {
                                startActivity(Intent(Settings.ACTION_REQUEST_SET_AUTOFILL_SERVICE)
                                    .setData(Uri.parse("package:$packageName")))
                                result.success(null)
                            } catch (_: Exception) {
                                result.error("unavailable", "Abra as configurações do Android.", null)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
