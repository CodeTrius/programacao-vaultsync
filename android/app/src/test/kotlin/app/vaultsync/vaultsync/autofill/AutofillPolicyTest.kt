package app.vaultsync.vaultsync.autofill

import org.junit.Assert.*
import org.junit.Test

class AutofillPolicyTest {
    private fun classify(hints: List<String> = emptyList(), autocomplete: String? = null,
                         type: Int = 0, html: String? = null, id: String? = null) =
        AutofillPolicy.classify(hints, autocomplete, type, html, id)

    @Test fun explicitLoginHints() {
        assertEquals(LoginField.USERNAME, classify(listOf("username")))
        assertEquals(LoginField.USERNAME, classify(listOf("emailAddress")))
        assertEquals(LoginField.PASSWORD, classify(listOf("password")))
        assertEquals(LoginField.PASSWORD, classify(autocomplete = "section-login current-password"))
    }

    @Test fun rejectNewPasswordOtpAndPaymentEvenWithPasswordInputType() {
        for (hint in listOf("newPassword", "smsOTPCode", "creditCardNumber", "phoneNumber")) {
            assertNull(classify(listOf(hint), type = 0x81))
        }
        for (hint in listOf("new-password", "one-time-code", "cc-number", "off")) {
            assertNull(classify(autocomplete = hint, type = 0x81))
        }
        assertNull(classify(listOf("username", "password")))
        assertNull(classify(listOf("password", "newPassword")))
    }

    @Test fun conservativeFallback() {
        assertEquals(LoginField.PASSWORD, classify(type = 0x81))
        assertEquals(LoginField.USERNAME, classify(type = 0x21))
        assertEquals(LoginField.PASSWORD, classify(html = "password"))
        assertEquals(LoginField.USERNAME, classify(id = "email"))
        assertNull(classify(type = 2)) // Do not interpret a PIN/OTP as an account password.
        assertNull(classify(id = "search"))
    }

    private fun field(id: Int, kind: LoginField, scope: Int = 1,
                      domain: String? = null, focused: Boolean = false) =
        Candidate(id, kind, scope, domain, focused)

    @Test fun selectsFocusedLoginOnly() {
        val fields = listOf(field(1, LoginField.USERNAME, focused = true),
            field(2, LoginField.PASSWORD))
        assertEquals(fields, selectLoginFields(fields))
    }

    @Test fun doesNotMixFormsWindowsOrDomains() {
        val focus = field(1, LoginField.PASSWORD, domain = "example.com", focused = true)
        assertEquals(listOf(focus), selectLoginFields(listOf(focus,
            field(2, LoginField.USERNAME, scope = 2, domain = "example.com"),
            field(3, LoginField.USERNAME, domain = "other.example"))))
    }

    @Test fun rejectsAmbiguousOrDuplicatedFields() {
        assertNull(selectLoginFields(listOf(field(1, LoginField.PASSWORD, focused = true),
            field(2, LoginField.PASSWORD))))
        assertNull(selectLoginFields(listOf(field(1, LoginField.USERNAME, focused = true),
            field(1, LoginField.PASSWORD))))
        assertNull(selectLoginFields(listOf(field(1, LoginField.USERNAME))))
        assertNull(selectLoginFields(listOf(field(1, LoginField.USERNAME, focused = true),
            field(2, LoginField.PASSWORD, focused = true))))
    }

    @Test fun rejectsSpoofingInDisplayedDomains() {
        assertEquals("example.com", AutofillPolicy.domain("EXAMPLE.com."))
        for (domain in listOf("https://example.com", "example.com/evil", "user@example.com",
            "example.com\ntrusted.com", "example..com", "example.com:443", "")) {
            assertNull(domain, AutofillPolicy.domain(domain))
        }
        assertEquals("VaultSync", AutofillPolicy.displayLabel("Vault\u202eSync\n"))
    }

    @Test fun authenticationLeaseCannotBeUsedConcurrently() {
        val cache = RequestCache<String>({ 0 })
        val token = cache.put("metadata")
        assertEquals("metadata", cache.claim(token)?.first)
        assertNull(cache.claim(token))
        assertTrue(cache.isClaimed(token))
        cache.release(token)
        assertFalse(cache.isClaimed(token))
        assertEquals("metadata", cache.claim(token)?.first) // Requires a new auth activity.
    }

    @Test fun expiredCancelledAndUnknownTokensAreRejected() {
        var time = 0L
        val cache = RequestCache<String>({ time }, 100)
        val expired = cache.put("metadata")
        cache.claim(expired)
        time = 100
        assertFalse(cache.isClaimed(expired))
        cache.release(expired)
        assertNull(cache.claim(expired))
        val canceled = cache.put("metadata")
        cache.claim(canceled)
        cache.remove(canceled)
        assertFalse(cache.isClaimed(canceled))
        assertNull(cache.claim(canceled))
        assertNull(cache.claim("forged"))
    }

    @Test fun requestCacheIsBounded() {
        val cache = RequestCache<String>({ 0 })
        val oldest = cache.put("old")
        repeat(8) { cache.put("metadata") }
        assertNull(cache.claim(oldest))
    }
}
