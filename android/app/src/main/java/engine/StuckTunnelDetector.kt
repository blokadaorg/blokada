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
 * Stuck means: something went out (tx grew) and for at least [windowMs] since
 * then nothing came back (rx unchanged). The window starts at the last sample
 * before tx grew, so idle time before the first unanswered packet does not
 * count. Handshake age is not used: on a healthy tunnel it reads up to 120 s
 * between rekeys, even under traffic. An idle tunnel sends nothing, so it
 * never counts as stuck.
 */
class StuckTunnelDetector(private val windowMs: Long = 20_000L) {
    private var lastRx = -1L
    private var txAtLastRx = 0L
    private var lastSampleMs = 0L

    // Start of the unanswered window, or -1 while nothing waits for a reply.
    private var unansweredSinceMs = -1L

    /** Returns true when the tunnel counts as stuck after this sample. */
    fun sample(rxBytes: Long, txBytes: Long, nowMs: Long): Boolean {
        val previousSampleMs = lastSampleMs
        lastSampleMs = nowMs
        // Counters going down means a new tunnel, so start over.
        if (lastRx < 0 || rxBytes != lastRx || txBytes < txAtLastRx) {
            lastRx = rxBytes
            txAtLastRx = txBytes
            unansweredSinceMs = -1L
            return false
        }
        if (txBytes == txAtLastRx) return false
        // The first unanswered bytes left after the previous sample.
        if (unansweredSinceMs < 0) unansweredSinceMs = previousSampleMs
        return nowMs - unansweredSinceMs >= windowMs
    }
}
