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

/**
 * Holds items until the receiver is ready. Commands come from the main thread and
 * from background ones (FCM), so checking, queueing and opening share one lock: an
 * item is either in what [open] returns or refused, never lost.
 */
internal class StartupQueue<T> {
    private var opened = false
    private val items = mutableListOf<T>()

    /** Queues the item and returns true, or returns false once opened. */
    @Synchronized
    fun offer(item: T): Boolean {
        if (opened) return false
        items.add(item)
        return true
    }

    /** Stops queueing and returns what was queued, in order. */
    @Synchronized
    fun open(): List<T> {
        opened = true
        val queued = items.toList()
        items.clear()
        return queued
    }
}
