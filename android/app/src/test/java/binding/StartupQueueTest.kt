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

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.Callable
import java.util.concurrent.CyclicBarrier
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

class StartupQueueTest {

    @Test
    fun queuesInOrderUntilOpened() {
        val queue = StartupQueue<Int>()
        assertTrue(queue.offer(1))
        assertTrue(queue.offer(2))
        assertEquals(listOf(1, 2), queue.open())
        assertFalse(queue.offer(3))
        assertEquals(emptyList<Int>(), queue.open())
    }

    @Test
    fun concurrentOffersAllArriveOnce() = repeat(ROUNDS) {
        val queue = StartupQueue<Int>()
        race { thread -> repeat(PER_THREAD) { queue.offer(thread * PER_THREAD + it) } }
        assertEquals((0 until THREADS * PER_THREAD).toList(), queue.open().sorted())
    }

    @Test
    fun offersRacingOpenAreQueuedOrRefusedNeverLost() = repeat(ROUNDS) {
        val queue = StartupQueue<Int>()
        val results = race { thread ->
            if (thread == 0) queue.open()
            else (0 until PER_THREAD).map { thread * PER_THREAD + it }.filter { !queue.offer(it) }
        }
        // Nothing may be left behind, since only the first open() is delivered.
        assertEquals(emptyList<Int>(), queue.open())
        val expected = (PER_THREAD until THREADS * PER_THREAD).toList()
        assertEquals(expected, results.flatten().sorted())
    }

    private fun <R> race(block: (Int) -> R): List<R> {
        val pool = Executors.newFixedThreadPool(THREADS)
        try {
            val start = CyclicBarrier(THREADS)
            return (0 until THREADS)
                .map { thread -> pool.submit(Callable { start.await(); block(thread) }) }
                .map { it.get(10, TimeUnit.SECONDS) }
        } finally {
            pool.shutdownNow()
        }
    }

    private companion object {
        const val ROUNDS = 200
        const val THREADS = 4
        const val PER_THREAD = 100
    }
}
