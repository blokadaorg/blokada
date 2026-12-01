/*
 * This file is part of Blokada.
 *
 * This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/.
 *
 * Copyright © 2023 Blocka AB. All rights reserved.
 *
 * @author Karol Gusak (karol@blocka.net)
 */

package binding

import channel.command.CommandEvents
import channel.command.CommandName
import channel.command.CommandOps
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.GlobalScope
import kotlinx.coroutines.launch
import service.FlutterService
import kotlin.coroutines.resume
import kotlin.coroutines.suspendCoroutine

object CommandBinding : CommandOps {
    private val cmd by lazy { CommandEvents(flutter.engine.dartExecutor.binaryMessenger) }
    private val flutter by lazy { FlutterService }

    private val queue = StartupQueue<Triple<CommandName, String?, String?>>()
    private var scope = CoroutineScope(Dispatchers.Main)

    init {
        CommandOps.setUp(flutter.engine.dartExecutor.binaryMessenger, this)
    }

    override fun doCanAcceptCommands(callback: (Result<Unit>) -> Unit) {
        val queued = queue.open()
        scope.launch {
            queued.forEach { (cmd, p1, p2) ->
                when {
                    p1 != null && p2 != null -> execute(cmd, p1, p2)
                    p1 != null -> execute(cmd, p1)
                    else -> execute(cmd)
                }
            }
        }
        callback(Result.success(Unit))
    }

    suspend fun execute(command: CommandName) = suspendCoroutine { cont ->
        if (queue.offer(Triple(command, null, null))) {
            cont.resume(Unit)
        } else {
            scope.launch {
                cmd.onCommand(command.name, 2) { cont.resume(Unit) }
            }
        }
    }

    suspend fun execute(command: CommandName, p1: String) = suspendCoroutine { cont ->
        if (queue.offer(Triple(command, p1, null))) {
            cont.resume(Unit)
        } else {
            scope.launch {
                cmd.onCommandWithParam(command.name, p1, 2) { cont.resume(Unit) }
            }
        }
    }

    suspend fun execute(command: CommandName, p1: String, p2: String) = suspendCoroutine { cont ->
        if (queue.offer(Triple(command, p1, p2))) {
            cont.resume(Unit)
        } else {
            scope.launch {
                cmd.onCommandWithParams(command.name, p1, p2, 2) { cont.resume(Unit) }
            }
        }
    }
}