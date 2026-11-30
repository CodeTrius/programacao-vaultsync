package app.vaultsync.vaultsync.autofill

import java.net.IDN
import java.util.Locale
import java.util.UUID

internal enum class LoginField { USERNAME, PASSWORD }

// Pure policy: never receives field values, passwords, page text or HTML bodies.
internal object AutofillPolicy {
    fun classify(hints: List<String>, autocomplete: String?, inputType: Int,
                 htmlType: String?, idEntry: String?): LoginField? {
        val tokens = hints.map { it.lowercase(Locale.ROOT) } +
            (autocomplete?.lowercase(Locale.ROOT)?.split(Regex("\\s+")) ?: emptyList())
        if (tokens.any { it in setOf("newpassword", "new-password", "newusername",
                "one-time-code", "smsotpcode", "off") || it.startsWith("creditcard") ||
                it.startsWith("cc-") }) return null
        val password = tokens.any { it == "password" || it == "current-password" }
        val username = tokens.any { it in setOf("username", "emailaddress", "email") }
        if (password && username) return null
        if (password) return LoginField.PASSWORD
        if (username) return LoginField.USERNAME
        if (tokens.isNotEmpty()) return null
        val kind = inputType and 0xf
        val variation = inputType and 0xff0
        if (kind == 1 && variation in setOf(0x80, 0x90, 0xe0)) return LoginField.PASSWORD
        if (kind == 1 && variation in setOf(0x20, 0xd0)) return LoginField.USERNAME
        if (htmlType?.lowercase(Locale.ROOT) == "password") return LoginField.PASSWORD
        if (htmlType?.lowercase(Locale.ROOT) == "email") return LoginField.USERNAME
        val id = idEntry?.lowercase(Locale.ROOT)
        return if (id in setOf("username", "user_name", "email", "email_address", "login")) {
            LoginField.USERNAME
        } else null
    }

    fun domain(raw: String): String? = try {
        val value = IDN.toASCII(raw.trimEnd('.'), IDN.USE_STD3_ASCII_RULES)
            .lowercase(Locale.ROOT)
        value.takeIf { it.length in 1..253 && !it.contains("..") &&
            it.split('.').all { part -> part.length in 1..63 } }
    } catch (_: IllegalArgumentException) { null }

    fun displayLabel(raw: String): String = raw.filter {
        !it.isISOControl() && Character.getType(it) != Character.FORMAT.toInt()
    }.take(100)
}

internal data class Candidate<T>(val id: T, val kind: LoginField, val scope: Int,
                                 val domain: String?, val focused: Boolean)

internal fun <T> selectLoginFields(candidates: List<Candidate<T>>): List<Candidate<T>>? {
    val focus = candidates.singleOrNull { it.focused } ?: return null
    val group = candidates.filter { it.scope == focus.scope && it.domain == focus.domain }
    // Never combine multiple forms, duplicate fields or ambiguous password changes.
    if (group.size !in 1..2 || group.map { it.kind }.distinct().size != group.size ||
        group.map { it.id }.distinct().size != group.size) return null
    return group
}

// Metadata/AutofillIds only. Short-lived, bounded, one active authentication per request.
internal class RequestCache<T>(private val now: () -> Long, private val ttlMs: Long = 120_000) {
    private data class Record<T>(val value: T, val deadline: Long, var claimed: Boolean = false)
    private val records = linkedMapOf<String, Record<T>>()

    @Synchronized fun put(value: T): String {
        records.entries.removeAll { it.value.deadline <= now() }
        while (records.size >= 8) records.remove(records.keys.first())
        val token = UUID.randomUUID().toString()
        records[token] = Record(value, now() + ttlMs)
        return token
    }

    @Synchronized fun claim(token: String): Pair<T, Long>? {
        val record = records[token] ?: return null
        if (record.deadline <= now()) { records.remove(token); return null }
        if (record.claimed) return null
        record.claimed = true
        return record.value to record.deadline
    }

    @Synchronized fun isClaimed(token: String): Boolean = records[token]?.let {
        it.claimed && it.deadline > now()
    } ?: false

    @Synchronized fun release(token: String) {
        val record = records[token] ?: return
        if (record.deadline <= now()) records.remove(token) else record.claimed = false
    }

    @Synchronized fun remove(token: String) { records.remove(token) }
}
