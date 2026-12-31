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
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Test

class RestoreKeyJsonTest {

    private val challenge = ByteArray(32) { it.toByte() }

    @Test
    fun accountIdRoundTripsThroughUserHandle() {
        val create = Json.parseToJsonElement(
            RestoreKeyJson.createRequest("abcdefabcdef", challenge)
        ).jsonObject
        val userId = create["user"]!!.jsonObject["id"]!!.jsonPrimitive.content

        // What Credential Manager hands back on the new device.
        val response = """{"id":"x","rawId":"x","type":"public-key",
            "response":{"clientDataJSON":"e30","authenticatorData":"AA","signature":"AA",
            "userHandle":"$userId"}}"""

        assertEquals("abcdefabcdef", RestoreKeyJson.accountIdFrom(response))
    }

    @Test
    fun visibleNamesDoNotCarryTheAccountId() {
        val json = RestoreKeyJson.createRequest("abcdefabcdef", challenge)
        val user = Json.parseToJsonElement(json).jsonObject["user"]!!.jsonObject
        assertFalse(user["name"]!!.jsonPrimitive.content.contains("abcdefabcdef"))
        assertFalse(user["displayName"]!!.jsonPrimitive.content.contains("abcdefabcdef"))
    }

    @Test
    fun requestsUseTheSameRelyingParty() {
        val create = Json.parseToJsonElement(
            RestoreKeyJson.createRequest("abcdefabcdef", challenge)
        ).jsonObject
        val get = Json.parseToJsonElement(RestoreKeyJson.getRequest(challenge)).jsonObject
        assertEquals(
            create["rp"]!!.jsonObject["id"]!!.jsonPrimitive.content,
            get["rpId"]!!.jsonPrimitive.content
        )
    }

    @Test
    fun paddedUserHandleIsAccepted() {
        // "abcdefabcde" is 11 bytes, so its base64 carries padding.
        val response = """{"response":{"userHandle":"YWJjZGVmYWJjZGU="}}"""
        assertEquals("abcdefabcde", RestoreKeyJson.accountIdFrom(response))
    }

    @Test
    fun malformedResponsesGiveNoAccount() {
        assertNull(RestoreKeyJson.accountIdFrom("not json"))
        assertNull(RestoreKeyJson.accountIdFrom("""{"response":{}}"""))
        assertNull(RestoreKeyJson.accountIdFrom("""{"response":{"userHandle":"!!"}}"""))
        assertNull(RestoreKeyJson.accountIdFrom("""{"response":{"userHandle":""}}"""))
        assertNull(RestoreKeyJson.accountIdFrom("""[]"""))
    }
}
