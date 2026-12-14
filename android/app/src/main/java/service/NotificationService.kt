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

package service

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log
import utils.ExpiredFamilyNotification
import utils.ExpiredNotification
import utils.FamilyOnboardingNotification
import utils.NewMessageNotification
import utils.NotificationChannels
import utils.NotificationPrototype
import utils.OnboardingNotification
import utils.PauseTimeoutNotification
import utils.QuickSettingsNotification
import utils.AccountRescueNotification
import utils.ActivityLoggingReminderNotification
import utils.WeeklyReportNotification
import java.util.Calendar
import java.util.Date
import org.json.JSONObject

// TODO: make a channel level enum
val NOTIF_ACC_EXP = "accountExpired"
val NOTIF_ACC_EXP_FAM = "accountExpiredFamily"
val NOTIF_LEASE_EXP = "plusLeaseExpired"
val NOTIF_PAUSE = "pauseTimeout"
val NOTIF_ONBOARDING = "onboardingDnsAdvice"
val NOTIF_ONBOARDING_FAMILY = "onboardingDnsAdviceFamily"
val NOTIF_NEW_MESSAGE = "supportNewMessage"
val NOTIF_QUICKSETTINGS = "quickSettings" // Shown while QS is changing app status
val NOTIF_WEEKLY_REPORT = "weeklyReport"
val NOTIF_ACTIVITY_LOGGING_REMINDER = "activityLoggingReminder"
val NOTIF_ACCOUNT_RESCUE = "accountRescue"
// Reminder after pausing from the stuck Plus tunnel prompt (#381)
val NOTIF_STUCK_TUNNEL_REMINDER = "stuckTunnelReminder"
private const val WEEKLY_REPORT_BACKGROUND_LEAD_MS = 60 * 60 * 1000L
private const val WEEKLY_REPORT_REFRESH_TITLE = "Weekly report updated"
private const val WEEKLY_REPORT_REFRESH_BODY = "Your weekly report is updated."

    object NotificationService {
        private val context by lazy { ContextService }
        private val notificationManager by lazy {
            context.requireContext()
                .getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
    }
    private val alarmManager by lazy {
        context.requireContext().getSystemService(Context.ALARM_SERVICE) as AlarmManager
    }

    private var useChannels: Boolean = false

    init {
        NotificationChannels.values().forEach {
            createNotificationChannel(it)
        }
        useChannels = true
    }

    /**
     * Schedules [notificationId] for [atWhen]. A failure means nothing was
     * scheduled; the caller reports it back to Dart so it lands in the share
     * log instead of the notification vanishing without a trace.
     */
    fun show(notificationId: String, atWhen: Date, body: String? = null, scheduleBackground: Boolean = true): Result<Unit> {
        if (EnvironmentService.getFlavor() == "family" && notificationId == NOTIF_WEEKLY_REPORT) {
            Log.d("NotificationService", "Skipping weekly report scheduling on family flavor")
            return Result.success(Unit)
        }
        if (notificationId == NOTIF_WEEKLY_REPORT) {
            val payload = WeeklyReportPayload.fromJson(body)
            if (payload == null || payload.title.isNullOrEmpty() || payload.body.isNullOrEmpty()) {
                return Result.failure(Exception("invalid weekly report payload"))
            }
        }
        // The rescue copy is composed in Dart, so a malformed body would only
        // surface as an empty notification at alarm time, long after the cause
        // is traceable. Reject it here as well as in the receiver.
        if (notificationId == NOTIF_ACCOUNT_RESCUE) {
            val payload = AccountRescuePayload.fromJson(body)
            if (payload == null || payload.title.isNullOrEmpty() || payload.body.isNullOrEmpty()) {
                return Result.failure(Exception("invalid account rescue payload"))
            }
        }
        // Every notification the alarm receiver builds posts to BLOCKA.
        blockedReason(NotificationChannels.BLOCKA)?.let { reason ->
            // An alarm queued earlier would keep its old time and payload and
            // could still fire once notifications are back on, so drop it too.
            cancelAlarm(notificationId)
            return Result.failure(Exception("not scheduling $notificationId: $reason"))
        }
        val ctx = context.requireAppContext()
        val intent = Intent(ctx, NotificationAlarmReceiver::class.java)
        intent.putExtra("id", notificationId)
        if (body != null) intent.putExtra("body", body)
        val pendingIntent = PendingIntent.getBroadcast(
            ctx,
            notificationId.hashCode(),
            intent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )

        val calendar = Calendar.getInstance()
        calendar.time = atWhen

        alarmManager.set(AlarmManager.RTC_WAKEUP, calendar.timeInMillis, pendingIntent)
        Log.d("NotificationService", "Scheduled $notificationId at ${calendar.time}")
        return Result.success(Unit)
    }

    fun dismissAll() {
        notificationManager.cancelAll()
    }

    fun cancel(notificationId: String) {
        cancelAlarm(notificationId)
        notificationIntId(notificationId)?.let(notificationManager::cancel)
    }

    // Cancels only the pending alarm, leaving an already delivered
    // notification in place. Same PendingIntent identity as show().
    private fun cancelAlarm(notificationId: String) {
        val ctx = context.requireAppContext()
        val intent = Intent(ctx, NotificationAlarmReceiver::class.java)
        intent.putExtra("id", notificationId)
        val pendingIntent = PendingIntent.getBroadcast(
            ctx,
            notificationId.hashCode(),
            intent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        alarmManager.cancel(pendingIntent)
        pendingIntent.cancel()
    }

    fun show(notification: NotificationPrototype) {
        val builder = notification.create(context.requireContext())
        if (useChannels) builder.setChannelId(notification.channel.name)
        val n = builder.build()
        if (notification.autoCancel) n.flags = Notification.FLAG_AUTO_CANCEL
        notificationManager.notify(notification.id, n)
    }

    fun build(notification: NotificationPrototype): Notification {
        val builder = notification.create(context.requireContext())
        if (useChannels) builder.setChannelId(notification.channel.name)
        val n = builder.build()
        if (notification.autoCancel) n.flags = Notification.FLAG_AUTO_CANCEL
        return n
    }

    fun cancel(notification: NotificationPrototype) {
        notificationManager.cancel(notification.id)
    }

    private fun createNotificationChannel(channel: NotificationChannels) {
        val mChannel = NotificationChannel(
            channel.name,
            channel.title,
            channel.importance
        )
        notificationManager.createNotificationChannel(mChannel)
    }

    fun hasPermissions(): Boolean {
        return notificationManager.areNotificationsEnabled()
    }

    /**
     * Why the system would drop a notification posted now, or null if it would
     * be shown. NotificationManager.notify() discards a notification silently
     * when the app or its channel is turned off, so callers check this first
     * and log the reason instead.
     */
    fun blockedReason(channel: NotificationChannels? = null): String? {
        if (!notificationManager.areNotificationsEnabled()) {
            return "notifications are disabled for the app"
        }
        if (channel != null) {
            val systemChannel = notificationManager.getNotificationChannel(channel.name)
            if (systemChannel?.importance == NotificationManager.IMPORTANCE_NONE) {
                return "notification channel ${channel.name} is disabled"
            }
        }
        return null
    }

}

class NotificationAlarmReceiver : BroadcastReceiver() {
    private val notification by lazy { NotificationService }

    override fun onReceive(context: Context, intent: Intent) {
        val n = when (intent.getStringExtra("id")) {
            NOTIF_ACC_EXP -> ExpiredNotification()
            NOTIF_ACC_EXP_FAM -> ExpiredFamilyNotification()
            NOTIF_ONBOARDING -> OnboardingNotification()
            NOTIF_ONBOARDING_FAMILY -> FamilyOnboardingNotification()
            NOTIF_NEW_MESSAGE -> NewMessageNotification(intent.getStringExtra("body"))
            NOTIF_QUICKSETTINGS -> QuickSettingsNotification()
            NOTIF_STUCK_TUNNEL_REMINDER -> PauseTimeoutNotification()
            NOTIF_WEEKLY_REPORT -> {
                val payload = WeeklyReportPayload.fromJson(intent.getStringExtra("body"))
                if (payload == null || payload.title.isNullOrEmpty() || payload.body.isNullOrEmpty()) {
                    Log.e("NotificationService", "Skipping weekly report display due to invalid payload")
                    null
                } else {
                    WeeklyReportNotification(payload.title, payload.body)
                }
            }
            NOTIF_ACTIVITY_LOGGING_REMINDER ->
                ActivityLoggingReminderNotification(intent.getStringExtra("body"))
            NOTIF_ACCOUNT_RESCUE -> {
                val payload = AccountRescuePayload.fromJson(intent.getStringExtra("body"))
                if (payload == null || payload.title.isNullOrEmpty() || payload.body.isNullOrEmpty()) {
                    Log.e("NotificationService", "Skipping account rescue display due to invalid payload")
                    null
                } else {
                    AccountRescueNotification(payload.title, payload.body)
                }
            }
            else -> null
        }

        if (n == null) return
        // The alarm can fire hours after scheduling, and the user may have
        // turned notifications off since. Only logcat here: routing through
        // the share log would boot a Flutter engine from a bare broadcast.
        val blocked = notification.blockedReason(n.channel)
        if (blocked != null) {
            Log.w("NotificationService", "Dropping ${intent.getStringExtra("id")}: $blocked")
            return
        }
        notification.show(n)
    }
}

private fun notificationIntId(notificationId: String): Int? {
    return when (notificationId) {
        NOTIF_ACC_EXP -> 4
        NOTIF_ACC_EXP_FAM -> 5
        NOTIF_LEASE_EXP -> 22
        NOTIF_PAUSE -> 23
        NOTIF_ONBOARDING -> 6
        NOTIF_ONBOARDING_FAMILY -> 7
        NOTIF_NEW_MESSAGE -> 8
        NOTIF_QUICKSETTINGS -> 9
        NOTIF_WEEKLY_REPORT -> 25
        NOTIF_ACTIVITY_LOGGING_REMINDER -> 26
        NOTIF_ACCOUNT_RESCUE -> 27
        // Delivered as PauseTimeoutNotification, so cancel dismisses it too.
        NOTIF_STUCK_TUNNEL_REMINDER -> 23
        else -> null
    }
}

data class WeeklyReportPayload(
    val title: String?,
    val body: String?,
    val refreshedTitle: String?,
    val refreshedBody: String?,
    val backgroundLeadMs: Long
) {
    fun toJson(): String {
        val json = JSONObject()
        if (title != null) json.put("title", title)
        if (body != null) json.put("body", body)
        if (refreshedTitle != null) json.put("refreshedTitle", refreshedTitle)
        if (refreshedBody != null) json.put("refreshedBody", refreshedBody)
        json.put("backgroundLeadMs", backgroundLeadMs)
        return json.toString()
    }

    fun refreshed(ctx: Context): WeeklyReportPayload {
        val titleValue = refreshedTitle ?: WEEKLY_REPORT_REFRESH_TITLE
        val bodyValue = refreshedBody ?: WEEKLY_REPORT_REFRESH_BODY
        return WeeklyReportPayload(
            title = titleValue,
            body = bodyValue,
            refreshedTitle = refreshedTitle,
            refreshedBody = refreshedBody,
            backgroundLeadMs = backgroundLeadMs
        )
    }

    companion object {
        fun fromJson(body: String?): WeeklyReportPayload? {
            if (body == null) return null
            return try {
                val json = JSONObject(body)
                WeeklyReportPayload(
                    title = json.optString("title", null),
                    body = json.optString("body", null),
                    refreshedTitle = json.optString("refreshedTitle", null),
                    refreshedBody = json.optString("refreshedBody", null)
                        .ifEmpty { WEEKLY_REPORT_REFRESH_BODY + " (bg)" },
                    backgroundLeadMs = json.optLong("backgroundLeadMs", WEEKLY_REPORT_BACKGROUND_LEAD_MS)
                )
            } catch (e: Exception) {
                Log.e("NotificationService", "Failed to parse weekly report payload: ${e.message}")
                null
            }
        }
    }
}

// The account rescue copy is composed in Dart (it interpolates the account
// stats and the days left), so the native side only carries it through as a
// JSON body, the same way the weekly report does.
data class AccountRescuePayload(val title: String?, val body: String?) {
    companion object {
        fun fromJson(body: String?): AccountRescuePayload? {
            if (body == null) return null
            return try {
                val json = JSONObject(body)
                AccountRescuePayload(
                    title = json.optString("title", null),
                    body = json.optString("body", null),
                )
            } catch (e: Exception) {
                Log.e("NotificationService", "Failed to parse account rescue payload: ${e.message}")
                null
            }
        }
    }
}
