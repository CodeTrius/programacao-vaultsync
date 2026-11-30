package app.vaultsync.vaultsync.autofill

import android.app.assist.AssistStructure
import android.view.View
import android.view.autofill.AutofillId

internal data class LoginTarget(val packageName: String, val fields: List<Candidate<AutofillId>>) {
    val domain: String? get() = fields.first().domain
}

internal object LoginStructureParser {
    fun parse(structure: AssistStructure, ownPackage: String): LoginTarget? {
        val receiver = structure.activityComponent?.packageName ?: return null
        if (receiver == ownPackage || !receiver.matches(Regex("[a-zA-Z0-9_.]+"))) return null
        val candidates = mutableListOf<Candidate<AutofillId>>()
        var count = 0
        var nextScope = 0
        var rejected = false
        fun visit(node: AssistStructure.ViewNode, depth: Int, inheritedScope: Int,
                  inheritedDomain: String?) {
            if (rejected) return
            if (++count > 2000 || depth > 40) { rejected = true; return }
            if (node.visibility != View.VISIBLE) return
            val rawDomain = node.webDomain
            val domain = if (rawDomain.isNullOrEmpty()) inheritedDomain
                else AutofillPolicy.domain(rawDomain)
            if (!rawDomain.isNullOrEmpty() && domain == null) { rejected = true; return }
            val html = node.htmlInfo
            val tag = html?.tag?.lowercase(java.util.Locale.ROOT)
            val scope = if (tag == "form" || tag == "iframe" || domain != inheritedDomain) {
                ++nextScope
            } else inheritedScope
            val attributes = html?.attributes?.associate { it.first to it.second } ?: emptyMap()
            val id = node.autofillId
            if (id != null && node.isEnabled && node.autofillType == View.AUTOFILL_TYPE_TEXT) {
                val kind = AutofillPolicy.classify(node.autofillHints?.toList() ?: emptyList(),
                    attributes["autocomplete"], node.inputType, attributes["type"], node.idEntry)
                if (kind != null) candidates.add(Candidate(id, kind, scope, domain, node.isFocused))
                else if (node.isFocused) rejected = true
            }
            for (index in 0 until node.childCount) visit(node.getChildAt(index), depth + 1, scope, domain)
        }
        if (structure.windowNodeCount > 8) return null
        for (index in 0 until structure.windowNodeCount) {
            visit(structure.getWindowNodeAt(index).rootViewNode, 0, ++nextScope, null)
        }
        if (rejected) return null
        val selected = selectLoginFields(candidates) ?: return null
        return LoginTarget(receiver, selected)
    }
}
