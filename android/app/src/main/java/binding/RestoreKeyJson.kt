/*
 * This file is part of Blokada.
 *
 * This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/.
 *
 * Copyright © 2026 Blocka AB. All rights reserved.
 *
 * @author Karol Gusak (karol@blocka.net)
 */

package binding

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.addJsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import kotlinx.serialization.json.putJsonObject
import java.util.Base64

/**
 * The WebAuthn JSON that Restore Credentials takes and returns.
 *
 * A restore key is a passkey-shaped credential, normally verified by a relying
 * party server. We have none, and need none: the account ID already is the
 * secret that signs a user in, so it travels as the key's user handle, and the
 * app loads it through the same API check as a restore by ID. The challenge is
 * therefore generated locally and never verified.
 *
 * Kept free of Android classes so the JVM unit tests can cover it.
 */
object RestoreKeyJson {
    /** Relying party the key is created for. One key per app package. */
    const val RP_ID = "blokada.org"
    private const val RP_NAME = "Blokada"

    private val encoder = Base64.getUrlEncoder().withoutPadding()
    private val decoder = Base64.getUrlDecoder()

    /** Registration options for a key that holds [accountId]. */
    fun createRequest(accountId: String, challenge: ByteArray): String {
        return buildJsonObject {
            put("challenge", encoder.encodeToString(challenge))
            putJsonObject("rp") {
                put("id", RP_ID)
                put("name", RP_NAME)
            }
            putJsonObject("user") {
                put("id", encoder.encodeToString(accountId.toByteArray(Charsets.UTF_8)))
                // Not shown to the user, and must not carry the account ID.
                put("name", RP_NAME)
                put("displayName", RP_NAME)
            }
            putJsonArray("pubKeyCredParams") {
                addJsonObject {
                    put("type", "public-key")
                    put("alg", -7)
                }
                addJsonObject {
                    put("type", "public-key")
                    put("alg", -257)
                }
            }
            put("timeout", 60000)
            put("attestation", "none")
            putJsonArray("excludeCredentials") {}
            putJsonObject("authenticatorSelection") {
                put("residentKey", "required")
                put("userVerification", "discouraged")
            }
        }.toString()
    }

    /** Assertion options for reading the key back on a new device. */
    fun getRequest(challenge: ByteArray): String {
        return buildJsonObject {
            put("challenge", encoder.encodeToString(challenge))
            put("rpId", RP_ID)
            putJsonArray("allowCredentials") {}
            put("timeout", 60000)
            put("userVerification", "discouraged")
        }.toString()
    }

    /**
     * The account ID from a restore key's assertion, or null when the
     * response has no user handle or it is not valid base64url text.
     */
    fun accountIdFrom(authenticationResponseJson: String): String? {
        return try {
            val root = Json.parseToJsonElement(authenticationResponseJson).jsonObject
            val response = root["response"] as? JsonObject ?: return null
            val handle = (response["userHandle"] as? JsonPrimitive)?.content ?: return null
            val id = String(decoder.decode(handle.trimEnd('=')), Charsets.UTF_8)
            id.ifBlank { null }
        } catch (e: IllegalArgumentException) {
            // Malformed JSON (SerializationException is one) or base64.
            null
        }
    }
}
