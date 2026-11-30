package app.vaultsync.vaultsync.autofill

import android.app.PendingIntent
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.CancellationSignal
import android.os.SystemClock
import android.service.autofill.AutofillService
import android.service.autofill.Dataset
import android.service.autofill.FillCallback
import android.service.autofill.FillRequest
import android.service.autofill.FillResponse
import android.service.autofill.SaveCallback
import android.service.autofill.SaveRequest
import android.widget.RemoteViews
import app.vaultsync.vaultsync.R

internal object AutofillRequests {
    val cache = RequestCache<LoginTarget>(SystemClock::elapsedRealtime)
}

@Suppress("DEPRECATION")
class VaultAutofillService : AutofillService() {
    override fun onFillRequest(request: FillRequest, cancellationSignal: CancellationSignal,
                               callback: FillCallback) {
        if (Build.VERSION.SDK_INT < 31 || cancellationSignal.isCanceled) {
            callback.onSuccess(null)
            return
        }
        var token: String? = null
        val response = try {
            val structure = request.fillContexts.lastOrNull()?.structure
            val target = structure?.let { LoginStructureParser.parse(it, packageName) }
            if (target == null) null else {
                val requestToken = AutofillRequests.cache.put(target)
                token = requestToken
                val auth = Intent(this, AutofillActivity::class.java)
                    .setData(Uri.parse("vaultsync-autofill:$requestToken"))
                    .putExtra("requestToken", requestToken)
                val sender = PendingIntent.getActivity(this, 0, auth,
                    PendingIntent.FLAG_IMMUTABLE).intentSender
                val presentation = RemoteViews(packageName, R.layout.autofill_suggestion)
                presentation.setTextViewText(R.id.autofill_label, "Desbloquear VaultSync")
                presentation.setTextViewText(R.id.autofill_destination,
                    target.domain?.let { "Domínio informado: $it (não verificado)" } ?: target.packageName)
                val dataset = Dataset.Builder(presentation).setAuthentication(sender)
                target.fields.forEach { dataset.setValue(it.id, null) }
                FillResponse.Builder().addDataset(dataset.build()).build()
            }
        } catch (_: Exception) {
            token?.let { AutofillRequests.cache.remove(it) }
            null // Fail closed; never log AssistStructure or credentials.
        }
        val issued = token
        cancellationSignal.setOnCancelListener { issued?.let { AutofillRequests.cache.remove(it) } }
        if (!cancellationSignal.isCanceled) callback.onSuccess(response)
    }

    override fun onSaveRequest(request: SaveRequest, callback: SaveCallback) {
        // No SaveInfo is offered. Never capture passwords from other apps.
        callback.onFailure("Salve a credencial diretamente no VaultSync.")
    }
}
