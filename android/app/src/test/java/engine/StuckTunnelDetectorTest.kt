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

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class StuckTunnelDetectorTest {

    // Samples every 5 s, as the monitor polls.
    private fun StuckTunnelDetector.run(vararg rxTx: Pair<Long, Long>): List<Boolean> =
        rxTx.mapIndexed { i, (rx, tx) -> sample(rx, tx, i * 5_000L) }

    @Test
    fun blockedFromStartIsStuckAfterWindow() {
        // Measured on a device with a dead endpoint: rx stays 0, handshake
        // retries add 148 bytes every 5 s. Tx first grows after the 5 s sample.
        val result = StuckTunnelDetector().run(
            0L to 148L, 0L to 148L, 0L to 296L, 0L to 444L, 0L to 592L, 0L to 740L,
            0L to 888L
        )
        assertFalse(result[4]) // 15 s unanswered
        assertTrue(result[5]) // 20 s unanswered
        assertTrue(result[6])
    }

    @Test
    fun healthyTunnelUnderTrafficIsNotStuck() {
        val result = StuckTunnelDetector().run(
            52044L to 36884L, 104908L to 66980L, 106764L to 68948L,
            106876L to 69060L, 107340L to 69732L, 110268L to 72388L
        )
        assertTrue(result.none { it })
    }

    @Test
    fun idleTunnelIsNotStuck() {
        val result = StuckTunnelDetector().run(
            111276L to 72948L, 111276L to 72948L, 111276L to 72948L,
            111276L to 72948L, 111276L to 72948L, 111276L to 72948L
        )
        assertTrue(result.none { it })
    }

    @Test
    fun recoversWhenTrafficComesBack() {
        val d = StuckTunnelDetector()
        val result = d.run(
            0L to 148L, 0L to 296L, 0L to 444L, 0L to 592L, 0L to 740L, 900L to 1200L
        )
        assertTrue(result[4])
        assertFalse(result[5])
    }

    @Test
    fun countersResetByNewTunnelStartOver() {
        val d = StuckTunnelDetector()
        d.run(0L to 592L, 0L to 740L, 0L to 888L, 0L to 1036L)
        // A new tunnel reports lower tx: not stuck until a full window passes.
        assertFalse(d.sample(0L, 148L, 25_000L))
        assertFalse(d.sample(0L, 296L, 40_000L))
        assertTrue(d.sample(0L, 444L, 45_000L))
    }

    @Test
    fun idleTimeDoesNotCountTowardsTheWindow() {
        val d = StuckTunnelDetector()
        val idle = d.run(*Array(13) { 111276L to 72948L }) // 0..60 s idle
        assertTrue(idle.none { it })
        // The first packet after idle has waited one poll at most.
        assertFalse(d.sample(111276L, 73100L, 65_000L))
        assertFalse(d.sample(111276L, 73250L, 75_000L))
        assertTrue(d.sample(111276L, 73400L, 80_000L))
    }
}
