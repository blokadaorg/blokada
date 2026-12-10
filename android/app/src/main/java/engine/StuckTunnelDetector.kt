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

package engine

/**
 * Decides from WireGuard byte counters whether a tunnel is up but passing no
 * traffic, e.g. on a captive portal or a network that blocks UDP.
 *
 * Stuck means: for at least [windowMs] nothing came back (rx unchanged) while
 * something went out (tx grew). Handshake age is not used: on a healthy tunnel
 * it reads up to 120 s between rekeys, even under traffic. An idle tunnel sends
 * nothing, so it never counts as stuck.
 */
class StuckTunnelDetector(private val windowMs: Long = 20_000L) {
    private var lastRx = -1L
    private var rxUnchangedSinceMs = 0L
    private var txAtLastRx = 0L

    /** Returns true when the tunnel counts as stuck after this sample. */
    fun sample(rxBytes: Long, txBytes: Long, nowMs: Long): Boolean {
        // Counters going down means a new tunnel, so start over.
        if (lastRx < 0 || rxBytes != lastRx || txBytes < txAtLastRx) {
            lastRx = rxBytes
            rxUnchangedSinceMs = nowMs
            txAtLastRx = txBytes
            return false
        }
        return nowMs - rxUnchangedSinceMs >= windowMs && txBytes > txAtLastRx
    }
}
