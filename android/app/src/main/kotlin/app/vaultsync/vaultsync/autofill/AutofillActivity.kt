package app.vaultsync.vaultsync.autofill

import android.content.Intent
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.service.autofill.Dataset
import android.view.View
import android.view.WindowManager
import android.view.autofill.AutofillManager
import android.view.autofill.AutofillValue
import android.widget.RemoteViews
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import app.vaultsync.vaultsync.R

@Suppress("DEPRECATION")
class AutofillActivity : FlutterFragmentActivity() {
    private var target: LoginTarget? = null
    private var token: String? = null
    private var leaseToken: String? = null
    private var deadline = 0L
    private var completed = false
    private val handler = Handler(Looper.getMainLooper())
    private val expire = Runnable { cancelFill() }

    override fun getDartEntrypointFunctionName() = "autofillMain"
    override fun shouldHandleDeeplinking() = false

    override fun onCreate(savedInstanceState: Bundle?) {
        token = intent.getStringExtra("requestToken")
        val request = token?.let { AutofillRequests.cache.claim(it) }
        target = request?.first
        leaseToken = if (request != null) token else null
        deadline = request?.second ?: 0L
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        super.onCreate(savedInstanceState)
        window.decorView.importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS
        window.setHideOverlayWindows(true)
        setResult(RESULT_CANCELED)
        if (target == null) cancelFill()
        else handler.postDelayed(expire, (deadline - SystemClock.elapsedRealtime()).coerceAtLeast(0))
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vaultsync/autofill_request")
            .setMethodCallHandler { call, result ->
                if (call.method == "cancel") {
                    result.success(null)
                    cancelFill()
                    return@setMethodCallHandler
                }
                val current = target
                if (current == null || completed || SystemClock.elapsedRealtime() >= deadline ||
                    leaseToken?.let { AutofillRequests.cache.isClaimed(it) } != true) {
                    result.error("expired", "Solicitação expirada. Toque no campo novamente.", null)
                    cancelFill()
                    return@setMethodCallHandler
                }
                when (call.method) {
                    "request" -> {
                        val appLabel = try {
                            val info = packageManager.getApplicationInfo(current.packageName, 0)
                            AutofillPolicy.displayLabel(packageManager.getApplicationLabel(info).toString())
                        } catch (_: Exception) { current.packageName }
                        result.success(mapOf(
                            "token" to token, "packageName" to current.packageName,
                            "appLabel" to appLabel, "domain" to current.domain,
                            "username" to current.fields.any { it.kind == LoginField.USERNAME },
                            "password" to current.fields.any { it.kind == LoginField.PASSWORD },
                            "remainingMs" to (deadline - SystemClock.elapsedRealtime()),
                        ))
                    }
                    "complete" -> {
                        val username = call.argument<String>("username")
                        val password = call.argument<String>("password")
                        val validValues = current.fields.all {
                            val value = if (it.kind == LoginField.USERNAME) username else password
                            value != null && value.isNotEmpty() && value.length <= 16384
                        }
                        if (call.argument<String>("token") != token || !validValues ||
                            !hasWindowFocus() || isFinishing) {
                            result.error("invalid", "Preenchimento cancelado.", null)
                            cancelFill()
                        } else {
                            try {
                                val presentation = RemoteViews(packageName, R.layout.autofill_suggestion)
                                presentation.setTextViewText(R.id.autofill_label, "VaultSync")
                                val dataset = Dataset.Builder(presentation)
                                current.fields.forEach {
                                    dataset.setValue(it.id, AutofillValue.forText(
                                        if (it.kind == LoginField.USERNAME) username!! else password!!))
                                }
                                val response = Intent()
                                    .putExtra(AutofillManager.EXTRA_AUTHENTICATION_RESULT, dataset.build())
                                    .putExtra(AutofillManager.EXTRA_AUTHENTICATION_RESULT_EPHEMERAL_DATASET, true)
                                completed = true
                                target = null
                                token = null
                                setResult(RESULT_OK, response)
                                result.success(null)
                                finish()
                            } catch (_: Exception) {
                                result.error("failed", "Não foi possível preencher este formulário.", null)
                                cancelFill()
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun cancelFill() {
        if (!completed) setResult(RESULT_CANCELED)
        target = null
        token = null
        finish()
    }

    override fun onStop() {
        super.onStop()
        // Also cancel natively if Dart is suspended before receiving the lifecycle event.
        if (!completed) cancelFill()
    }

    override fun onDestroy() {
        handler.removeCallbacks(expire)
        leaseToken?.let { AutofillRequests.cache.release(it) }
        leaseToken = null
        target = null
        token = null
        super.onDestroy()
    }
}
