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

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import binding.AppBinding
import binding.CommandBinding
import binding.isActive
import binding.isWorking
import channel.app.AppStatus
import channel.command.CommandName
import com.wireguard.android.backend.Tunnel
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.GlobalScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import model.NetworkDescriptor
import service.ConnectivityService
import service.NOTIF_STUCK_TUNNEL_REMINDER
import service.NotificationService
import ui.MainApplication
import utils.Logger
import utils.NotificationChannels
import utils.StuckTunnelNotification
import utils.cause
import java.util.Date

/**
 * Watches the Plus tunnel and, when it stops passing traffic, offers to pause
 * protection with a notification (#381). Protection is never turned off
 * without the user's tap. After a pause from the prompt, a reminder fires
 * later unless the user resumes first.
 */
object StuckTunnelMonitor {
    private const val POLL_MS = 5_000L
    private const val REMINDER_DELAY_MS = 30 * 60 * 1000L

    // Within the receiver's goAsync() budget of about 10 s.
    private const val PAUSE_CHECKS = 10
    private const val PAUSE_CHECK_MS = 500L

    private val log = Logger("StuckTunnel")
    private val wgManager by lazy { MainApplication.getTunnelManager() }
    private val app by lazy { AppBinding }
    private val notification by lazy { NotificationService }
    private val scope = GlobalScope

    private var pollJob: Job? = null
    private var statusJob: Job? = null

    // Networks prompted on since protection was last resumed: at most one
    // prompt per network, even after switching away and back.
    private val promptedOn = mutableSetOf<NetworkDescriptor?>()

    private var promptShown = false
    private var blockedLogged = false

    @Synchronized
    fun start() {
        watchAppStatus()
        pollJob?.cancel()
        val detector = StuckTunnelDetector()
        pollJob = scope.launch(Dispatchers.IO) {
            while (isActive) {
                delay(POLL_MS)
                val tunnel = wgManager.getTunnels().firstOrNull()
                if (tunnel == null || tunnel.state != Tunnel.State.UP) break
                val stats = try {
                    wgManager.getTunnelStatistics(tunnel)
                } catch (ex: Exception) {
                    log.w("Could not read tunnel statistics".cause(ex))
                    continue
                }
                val stuck = detector.sample(stats.totalRx(), stats.totalTx(), System.currentTimeMillis())
                // Under the lock, so a sample taken before stop() cannot
                // show a prompt after it.
                synchronized(this@StuckTunnelMonitor) {
                    if (isActive) onSample(stuck)
                }
            }
        }
    }

    @Synchronized
    fun stop() {
        pollJob?.cancel()
        pollJob = null
        hidePrompt()
    }

    // Callers hold the monitor lock.
    private fun onSample(stuck: Boolean) {
        if (!stuck) {
            hidePrompt()
            return
        }
        if (promptShown) return
        // Not when paused, reconfiguring or in cloud-only mode.
        if (app.appStatus.value != AppStatus.ACTIVATEDPLUS) return
        val network = ConnectivityService.getActiveNetwork()
        if (network in promptedOn) return

        val blocked = notification.blockedReason(NotificationChannels.BLOCKA)
        if (blocked != null) {
            // Retried on later samples, so enabling notifications still works.
            if (!blockedLogged) log.w("Tunnel passes no traffic, cannot prompt: $blocked")
            blockedLogged = true
            return
        }
        log.w("Tunnel passes no traffic, offering to pause")
        notification.show(StuckTunnelNotification())
        promptedOn.add(network)
        promptShown = true
    }

    @Synchronized
    private fun hidePrompt() {
        if (!promptShown) return
        notification.cancel(StuckTunnelNotification())
        promptShown = false
    }

    // Called from the notification action. Uses the local-first pause: the
    // network may not reach the cloud API, and the normal pause stops the VPN
    // only after the cloud accepts it (#381).
    suspend fun pauseFromPrompt() {
        log.w("Pausing from the stuck tunnel prompt")
        hidePrompt()
        CommandBinding.execute(CommandName.PAUSE, "local")
        // The command can return before the pause took effect (queued at
        // startup, or a VPN stop still in progress): remind only once it did.
        if (!awaitPaused()) {
            log.w("Protection did not pause, not scheduling the reminder")
            return
        }
        val at = Date(System.currentTimeMillis() + REMINDER_DELAY_MS)
        notification.show(NOTIF_STUCK_TUNNEL_REMINDER, at).onFailure {
            log.w("Could not schedule the paused reminder".cause(it))
        }
    }

    private suspend fun awaitPaused(): Boolean {
        repeat(PAUSE_CHECKS) {
            val status = app.appStatus.value
            val paused = status == AppStatus.DEACTIVATED || status == AppStatus.PAUSED ||
                status == AppStatus.PAUSEDPLUS
            val tunnelUp = wgManager.getTunnels().any { it.state == Tunnel.State.UP }
            if (paused && !tunnelUp) return true
            delay(PAUSE_CHECK_MS)
        }
        return false
    }

    // Resuming protection cancels the reminder and allows new prompts. Only a
    // move from a settled inactive state counts: a gateway change passes
    // through RECONFIGURING without a pause and must not reset the budget.
    private fun watchAppStatus() {
        if (statusJob != null) return
        statusJob = scope.launch {
            var wasActive = false
            app.appStatus.collect { status ->
                if (status.isWorking()) return@collect
                val active = status.isActive()
                if (active && !wasActive) {
                    notification.cancel(NOTIF_STUCK_TUNNEL_REMINDER)
                    synchronized(this@StuckTunnelMonitor) {
                        promptedOn.clear()
                        blockedLogged = false
                    }
                }
                wasActive = active
            }
        }
    }
}

class StuckTunnelPauseReceiver : BroadcastReceiver() {
    private val log = Logger("StuckTunnel")

    override fun onReceive(context: Context, intent: Intent) {
        val pending = goAsync()
        GlobalScope.launch {
            try {
                StuckTunnelMonitor.pauseFromPrompt()
            } catch (ex: Exception) {
                log.e("Could not pause from the stuck tunnel prompt".cause(ex))
            } finally {
                pending.finish()
            }
        }
    }
}
