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
import binding.isActive
import channel.app.AppStatus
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

    private val log = Logger("StuckTunnel")
    private val wgManager by lazy { MainApplication.getTunnelManager() }
    private val app by lazy { AppBinding }
    private val notification by lazy { NotificationService }
    private val scope = GlobalScope

    private var pollJob: Job? = null
    private var statusJob: Job? = null

    // At most one prompt per network until protection is resumed.
    @Volatile
    private var promptedOn: NetworkDescriptor? = null

    @Volatile
    private var promptShown = false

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
                onSample(detector.sample(stats.totalRx(), stats.totalTx(), System.currentTimeMillis()))
            }
        }
    }

    @Synchronized
    fun stop() {
        pollJob?.cancel()
        pollJob = null
        hidePrompt()
    }

    private fun onSample(stuck: Boolean) {
        if (!stuck) {
            hidePrompt()
            return
        }
        if (promptShown) return
        // Not when paused, reconfiguring or in cloud-only mode.
        if (app.appStatus.value != AppStatus.ACTIVATEDPLUS) return
        val network = ConnectivityService.getActiveNetwork()
        if (network == promptedOn) return
        promptedOn = network

        notification.blockedReason(NotificationChannels.BLOCKA)?.let { reason ->
            log.w("Tunnel passes no traffic, cannot prompt: $reason")
            return
        }
        log.w("Tunnel passes no traffic, offering to pause")
        notification.show(StuckTunnelNotification())
        promptShown = true
    }

    private fun hidePrompt() {
        if (!promptShown) return
        notification.cancel(StuckTunnelNotification())
        promptShown = false
    }

    // Called from the notification action.
    suspend fun pauseFromPrompt() {
        log.w("Pausing from the stuck tunnel prompt")
        hidePrompt()
        app.pause()
        val at = Date(System.currentTimeMillis() + REMINDER_DELAY_MS)
        notification.show(NOTIF_STUCK_TUNNEL_REMINDER, at).onFailure {
            log.w("Could not schedule the paused reminder".cause(it))
        }
    }

    // Resuming protection cancels the reminder and allows a new prompt.
    private fun watchAppStatus() {
        if (statusJob != null) return
        statusJob = scope.launch {
            var wasActive = false
            app.appStatus.collect { status ->
                val active = status.isActive()
                if (active && !wasActive) {
                    notification.cancel(NOTIF_STUCK_TUNNEL_REMINDER)
                    promptedOn = null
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
