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

package utils

import android.content.Context
import android.app.PendingIntent
import android.content.Intent
import androidx.core.app.NotificationCompat
import model.BlokadaException
import org.blokada.R
import service.Localised
import service.NOTIF_WEEKLY_REPORT
import service.NOTIF_ACTIVITY_LOGGING_REMINDER
import service.NOTIF_ACCOUNT_RESCUE
import ui.MainActivity

private const val IMPORTANCE_NONE = 0
private const val IMPORTANCE_DEFAULT = 3
private const val IMPORTANCE_HIGH = 4

enum class NotificationChannels(val title: Localised, val importance: Int) {
    ACTIVITY("Activity", IMPORTANCE_NONE),
    ANNOUNCEMENT("Announcements", IMPORTANCE_HIGH),
    UPDATE("Updates", IMPORTANCE_HIGH),
    BLOCKA("Blokada Plus", IMPORTANCE_HIGH);
}

sealed class NotificationPrototype(
    val id: Int,
    val channel: NotificationChannels,
    val autoCancel: Boolean = false,
    val create: (ctx: Context) -> NotificationCompat.Builder
)

class ExpiredNotification : NotificationPrototype(
    4, NotificationChannels.BLOCKA,
    create = { ctx ->
        val b = NotificationCompat.Builder(ctx)
        b.setContentTitle(ctx.getString(R.string.notification_acc_header))
        b.setContentText(ctx.getString(R.string.notification_acc_subtitle))
        b.setStyle(
            NotificationCompat.BigTextStyle().bigText(ctx.getString(R.string.notification_acc_body))
        )
        //b.setSmallIcon(R.drawable.ic_stat_blokada)
        b.setSmallIcon(R.drawable.ic_stat_blokada)
        b.setPriority(NotificationCompat.PRIORITY_MAX)
        b.setVibrate(LongArray(0))

        val intentActivity = Intent(ctx, MainActivity::class.java)
        val piActivity = ctx.getPendingIntentForActivity(intentActivity, 0)
        b.setContentIntent(piActivity)
    }
)

class ExpiredFamilyNotification : NotificationPrototype(
    5, NotificationChannels.BLOCKA,
    create = { ctx ->
        val b = NotificationCompat.Builder(ctx)
        b.setContentTitle(ctx.getString(R.string.notification_acc_header))
        b.setContentText(ctx.getString(R.string.family_notification_subtitle))
        b.setStyle(
            NotificationCompat.BigTextStyle().bigText(ctx.getString(R.string.notification_acc_body))
        )
        //b.setSmallIcon(R.drawable.ic_stat_blokada)
        b.setSmallIcon(R.drawable.ic_stat_blokada)
        b.setPriority(NotificationCompat.PRIORITY_MAX)
        b.setVibrate(LongArray(0))

        val intentActivity = Intent(ctx, MainActivity::class.java)
        val piActivity = ctx.getPendingIntentForActivity(intentActivity, 0)
        b.setContentIntent(piActivity)
    }
)

class OnboardingNotification : NotificationPrototype(
    6, NotificationChannels.BLOCKA,
    create = { ctx ->
        val b = NotificationCompat.Builder(ctx)
        b.setContentTitle(ctx.getString(R.string.activated_header))
        b.setContentText(ctx.getString(R.string.dnsprofile_desc_android))
        b.setSmallIcon(R.drawable.ic_stat_blokada)
        b.setPriority(NotificationCompat.PRIORITY_MAX)
        b.setVibrate(LongArray(0))

        val intentActivity = Intent(ctx, MainActivity::class.java)
        val piActivity = ctx.getPendingIntentForActivity(intentActivity, 0)
        b.setContentIntent(piActivity)
    }
)

class FamilyOnboardingNotification : NotificationPrototype(
    7, NotificationChannels.BLOCKA,
    create = { ctx ->
        val b = NotificationCompat.Builder(ctx)
        b.setContentTitle(ctx.getString(R.string.activated_header))
        b.setContentText(ctx.getString(R.string.dnsprofile_desc_android))
        b.setSmallIcon(R.drawable.ic_stat_blokada)
        b.setPriority(NotificationCompat.PRIORITY_MAX)
        b.setVibrate(LongArray(0))

        val intentActivity = Intent(ctx, MainActivity::class.java)
        val piActivity = ctx.getPendingIntentForActivity(intentActivity, 0)
        b.setContentIntent(piActivity)
    }
)

class NewMessageNotification(val body: String?) : NotificationPrototype(
    8, NotificationChannels.BLOCKA,
    create = { ctx ->
        val b = NotificationCompat.Builder(ctx)
        b.setContentTitle(ctx.getString(R.string.notification_new_message_title))

        var c = "Tap to see the reply"
        if (!body.isNullOrEmpty()) {
            c = if (body.length > 32) body.substring(0, 32) + "..." else body
        }

        b.setContentText(c)
        b.setSmallIcon(R.drawable.ic_stat_blokada)
        b.setPriority(NotificationCompat.PRIORITY_MAX)
        b.setVibrate(LongArray(0))

        val intentActivity = Intent(ctx, MainActivity::class.java)
        val piActivity = ctx.getPendingIntentForActivity(intentActivity, 0)
        b.setContentIntent(piActivity)
    }
)

// Shown while QS is changing app status
class QuickSettingsNotification() : NotificationPrototype(
    9, NotificationChannels.BLOCKA,
    create = { ctx ->
        val b = NotificationCompat.Builder(ctx)
        b.setContentTitle("Blokada Plus VPN paused")
        b.setContentText("Tap to open Blokada and resume protection.")
        b.setSmallIcon(R.drawable.ic_stat_blokada)
        b.setPriority(NotificationCompat.PRIORITY_MAX)
        b.setVibrate(LongArray(0))

        val intentActivity = Intent(ctx, MainActivity::class.java)
        val piActivity = ctx.getPendingIntentForActivity(intentActivity, 0)
        b.setContentIntent(piActivity)
    }
)

// The following are the notifications for v6.
// The old ones are left untouched to not change v5 behavior
// in case we want separate flavors.

class AccountExpiredNotification : NotificationPrototype(
    21, NotificationChannels.BLOCKA,
    create = { ctx ->
        val b = NotificationCompat.Builder(ctx)
        b.setContentTitle(ctx.getString(R.string.notification_acc_header))
        b.setContentText(ctx.getString(R.string.notification_acc_subtitle))
        b.setStyle(
            NotificationCompat.BigTextStyle().bigText(
                ctx.getString(R.string.notification_acc_body)
            )
        )
        b.setSmallIcon(R.drawable.ic_stat_blokada)
        b.setPriority(NotificationCompat.PRIORITY_MAX)
        b.setVibrate(LongArray(0))

        val intentActivity = Intent(ctx, MainActivity::class.java)
        val piActivity = ctx.getPendingIntentForActivity(intentActivity, 0)
        b.setContentIntent(piActivity)
    }
)

// When Plus lease expires. This should normally not happen as leases are
// automatically extended while the account is active.
class PlusLeaseExpiredNotification : NotificationPrototype(
    22, NotificationChannels.BLOCKA,
    create = { ctx ->
        val b = NotificationCompat.Builder(ctx)
        b.setContentTitle(ctx.getString(R.string.notification_lease_header))
        b.setContentText(ctx.getString(R.string.notification_vpn_expired_subtitle))
        b.setStyle(
            NotificationCompat.BigTextStyle().bigText(
                ctx.getString(R.string.notification_generic_body)
            )
        )
        b.setSmallIcon(R.drawable.ic_stat_blokada)
        b.setPriority(NotificationCompat.PRIORITY_MAX)
        b.setVibrate(LongArray(0))

        val intentActivity = Intent(ctx, MainActivity::class.java)
        val piActivity = ctx.getPendingIntentForActivity(intentActivity, 0)
        b.setContentIntent(piActivity)
    }
)

// When timed-pause runs out.
class PauseTimeoutNotification : NotificationPrototype(
    23, NotificationChannels.BLOCKA,
    create = { ctx ->
        val b = NotificationCompat.Builder(ctx)
        b.setContentTitle(ctx.getString(R.string.notification_pause_header))
        b.setContentText(ctx.getString(R.string.notification_pause_subtitle))
        b.setStyle(
            NotificationCompat.BigTextStyle().bigText(
                ctx.getString(R.string.notification_pause_body)
            )
        )
        b.setSmallIcon(R.drawable.ic_stat_blokada)
        b.setPriority(NotificationCompat.PRIORITY_MAX)
        b.setVibrate(LongArray(0))

        val intentActivity = Intent(ctx, MainActivity::class.java)
        val piActivity = ctx.getPendingIntentForActivity(intentActivity, 0)
        b.setContentIntent(piActivity)
    }
)

class WeeklyReportNotification(
    private val titleOverride: String?,
    private val bodyOverride: String?
) : NotificationPrototype(
    25, NotificationChannels.BLOCKA,
    create = { ctx ->
        val b = NotificationCompat.Builder(ctx)
        val title = titleOverride ?: "Weekly report"
        val body = bodyOverride ?: "Your weekly report is ready."

        b.setContentTitle(title)
        b.setContentText(body)
        b.setStyle(NotificationCompat.BigTextStyle().bigText(body))
        b.setSmallIcon(R.drawable.ic_stat_blokada)
        b.setPriority(NotificationCompat.PRIORITY_MAX)
        b.setVibrate(LongArray(0))

        val intentActivity = Intent(ctx, MainActivity::class.java)
        intentActivity.putExtra("notificationId", NOTIF_WEEKLY_REPORT)
        val piActivity = ctx.getPendingIntentForActivity(intentActivity, 0)
        b.setContentIntent(piActivity)

        // Primary action: "See more". Opens the in-app destination — same as
        // tapping the notification body, but tagged with a SEE_MORE suffix for
        // symmetry with iOS. Dart splits on '|' so this lands in the same
        // weeklyReport branch as the default tap.
        val seeMoreIntent = Intent(ctx, MainActivity::class.java)
        seeMoreIntent.putExtra("notificationId", "$NOTIF_WEEKLY_REPORT|SEE_MORE")
        val piSeeMore = ctx.getPendingIntentForActivity(seeMoreIntent, 0)
        b.addAction(0, ctx.getString(R.string.notification_weekly_report_action_see_more), piSeeMore)

        // Secondary action: "Turn off weekly reports". Opens the app via
        // MainActivity with an OPT_OUT suffix; Dart toggles the opt-out
        // setting AND navigates to the notification settings so the user sees
        // the toggle move. Going through an Activity instead of a Broadcast
        // means we don't race the Flutter engine boot — the body-tap path
        // already proves the Activity entrypoint works.
        val optOutIntent = Intent(ctx, MainActivity::class.java)
        optOutIntent.putExtra("notificationId", "$NOTIF_WEEKLY_REPORT|OPT_OUT")
        val piOptOut = ctx.getPendingIntentForActivity(optOutIntent, 0)
        b.addAction(0, ctx.getString(R.string.notification_weekly_report_action_opt_out), piOptOut)
    }
)

class ActivityLoggingReminderNotification(
    private val bodyOverride: String?
) : NotificationPrototype(
    26, NotificationChannels.BLOCKA,
    create = { ctx ->
        val b = NotificationCompat.Builder(ctx)
        val title = "Privacy Pulse"
        val body = bodyOverride ?: "Enable activity logging to receive your weekly Privacy Pulse reports."

        b.setContentTitle(title)
        b.setContentText(body)
        b.setStyle(NotificationCompat.BigTextStyle().bigText(body))
        b.setSmallIcon(R.drawable.ic_stat_blokada)
        b.setPriority(NotificationCompat.PRIORITY_MAX)
        b.setVibrate(LongArray(0))

        val intentActivity = Intent(ctx, MainActivity::class.java)
        intentActivity.putExtra("notificationId", NOTIF_ACTIVITY_LOGGING_REMINDER)
        val piActivity = ctx.getPendingIntentForActivity(intentActivity, 0)
        b.setContentIntent(piActivity)
    }
)

// Sent to a user whose subscription is about to lapse. Title and body are
// composed in Dart (account stats and days left), so there is no fallback copy
// here — the receiver drops the notification if either is missing.
class AccountRescueNotification(
    private val title: String,
    private val body: String
) : NotificationPrototype(
    27, NotificationChannels.BLOCKA,
    create = { ctx ->
        val b = NotificationCompat.Builder(ctx)
        b.setContentTitle(title)
        b.setContentText(body)
        b.setStyle(NotificationCompat.BigTextStyle().bigText(body))
        b.setSmallIcon(R.drawable.ic_stat_blokada)
        b.setPriority(NotificationCompat.PRIORITY_MAX)
        b.setVibrate(LongArray(0))

        val intentActivity = Intent(ctx, MainActivity::class.java)
        intentActivity.putExtra("notificationId", NOTIF_ACCOUNT_RESCUE)
        val piActivity = ctx.getPendingIntentForActivity(intentActivity, 0)
        b.setContentIntent(piActivity)
    }
)

// When executing a command from the background (some silly android requirements)
class ExecutingCommandNotification : NotificationPrototype(
    24, NotificationChannels.ACTIVITY,
    create = { ctx ->
        val b = NotificationCompat.Builder(ctx)
        b.setContentTitle(ctx.getString(R.string.universal_status_processing))
        b.setSmallIcon(R.drawable.ic_stat_blokada)
        b.setPriority(NotificationCompat.PRIORITY_LOW)
        b.setVibrate(LongArray(0))
    }
)

fun notificationFromId(id: Int): NotificationPrototype {
    return when (id) {
        4 -> ExpiredNotification()
        5 -> AccountExpiredNotification()
        6 -> PlusLeaseExpiredNotification()
        7 -> PauseTimeoutNotification()
        else -> throw BlokadaException("unknown notification id")
    }
}

// Blokada Plus is on but the network passes no traffic through the tunnel
// (#381). The action pauses protection; the receiver lives in the six-only
// engine source set, so it is addressed by name.
const val STUCK_TUNNEL_PAUSE_RECEIVER = "engine.StuckTunnelPauseReceiver"

class StuckTunnelNotification : NotificationPrototype(
    28, NotificationChannels.BLOCKA,
    create = { ctx ->
        val b = NotificationCompat.Builder(ctx)
        val body = ctx.getString(R.string.notification_stuck_tunnel_body)
        b.setContentTitle(ctx.getString(R.string.notification_stuck_tunnel_header))
        b.setContentText(body)
        b.setStyle(NotificationCompat.BigTextStyle().bigText(body))
        b.setSmallIcon(R.drawable.ic_stat_blokada)
        b.setPriority(NotificationCompat.PRIORITY_MAX)
        b.setVibrate(LongArray(0))

        val intentActivity = Intent(ctx, MainActivity::class.java)
        b.setContentIntent(ctx.getPendingIntentForActivity(intentActivity, 0))

        val pauseIntent = Intent().setClassName(ctx, STUCK_TUNNEL_PAUSE_RECEIVER)
        val piPause = PendingIntent.getBroadcast(
            ctx, 28, pauseIntent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        b.addAction(0, ctx.getString(R.string.notification_stuck_tunnel_action_pause), piPause)
    }
)
