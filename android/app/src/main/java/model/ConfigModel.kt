/*
 * This file is part of Blokada.
 *
 * This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/.
 *
 * Copyright © 2021 Blocka AB. All rights reserved.
 *
 * @author Karol Gusak (karol@blocka.net)
 */

package model

import kotlinx.serialization.Serializable

@Serializable
data class LegacyGateway(
    val publicKey: String,
    val region: String,
    val location: String,
    val resourceUsagePercent: Long,
    val ipv4: String,
    val ipv6: String,
    val port: Long,
    val country: String? = null
) {
    fun niceName(): String {
        return location.split('-').map { it.capitalize() }.joinToString(" ")
    }
}

@Serializable
data class LegacyLease(
    val publicKey: String,
    val gatewayId: String,
    val alias: String?,
    val vip4: String,
    val vip6: String
)

@Serializable
data class BlockaConfig(
    val privateKey: PrivateKey,
    val publicKey: PublicKey,
    val keysGeneratedForAccountId: AccountId,
    val keysGeneratedForDevice: DeviceId,
    val lease: LegacyLease?,
    val gateway: LegacyGateway?,
    val vpnEnabled: Boolean,
    val tunnelEnabled: Boolean = false,
    val bypassedAppIds: List<String> = emptyList(),
    // Base64 WireGuard preshared key for this lease, null when it has none.
    val presharedKey: String? = null,
) {
    fun lease() = lease!!
    fun gateway() = gateway!!

    // The engine logs this config, so leave out the account ID and the keys.
    override fun toString() =
        "BlockaConfig(publicKey=$publicKey, " +
            "device=$keysGeneratedForDevice, lease=$lease, gateway=$gateway, " +
            "vpnEnabled=$vpnEnabled, tunnelEnabled=$tunnelEnabled, " +
            "bypassedAppIds=$bypassedAppIds, presharedKey=${if (presharedKey != null) "set" else "none"})"
}

// These settings are never backed up to the cloud
@Serializable
data class LocalConfig(
    val dnsChoice: DnsId, // Deprecated
    val useChromeTabs: Boolean = false,
    val useDarkTheme: Boolean? = null,
    val themeName: String? = null,
    val locale: String? = null,
    val ipv6: Boolean = true, // Deprecated
    val backup: Boolean = true,
    val useDnsOverHttps: Boolean = false, // Deprecated
    val useBlockaDnsInPlusMode: Boolean = true, // Deprecated
    val escaped: Boolean = false,
    val useForegroundService: Boolean = false, // Deprecated
    val pingToCheckNetwork: Boolean = false
)

// These settings are always backed up to the cloud (if possible)
@Serializable
data class SyncableConfig(
    val rateAppShown: Boolean,
    val notFirstRun: Boolean,
    val rated: Boolean = false
)
