//
//  This file is part of Blokada.
//
//  This Source Code Form is subject to the terms of the Mozilla Public
//  License, v. 2.0. If a copy of the MPL was not distributed with this
//  file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
//  Copyright © 2023 Blocka AB. All rights reserved.
//
//  @author Kar
//

import Foundation
import Factory
import Combine
import UIKit
import UserNotifications

let NOTIF_ACC_EXP = "accountExpired"
let NOTIF_LEASE_EXP = "plusLeaseExpired"
let NOTIF_PAUSE = "pauseTimeout"
let NOTIF_ONBOARDING = "onboardingDnsAdvice"
let NOTIF_ONBOARDING_FAMILY = "onboardingDnsAdviceFamily"
let NOTIF_ACC_EXP_FAMILY = "accountExpiredFamily"
let NOTIF_SUPPORT_NEWMSG = "supportNewMessage"
let NOTIF_WEEKLY_REFRESH = "weeklyRefresh"
let NOTIF_WEEKLY_REPORT = "weeklyReport"
let NOTIF_ACTIVITY_LOGGING_REMINDER = "activityLoggingReminder"
let NOTIF_ACCOUNT_RESCUE = "accountRescue"
let NOTIF_STUCK_TUNNEL_REMINDER = "stuckTunnelReminder"

// The stuck tunnel prompt is posted by the packet tunnel extension; these
// must match StuckTunnelMonitor.swift there (#381).
let NOTIF_STUCK_TUNNEL = "stuckTunnel"
let STUCK_TUNNEL_CATEGORY = "STUCK_TUNNEL_CATEGORY"
let STUCK_TUNNEL_ACTION_PAUSE = "PAUSE"
let WEEKLY_REPORT_BACKGROUND_LEAD_MS = 60 * 60 * 1000

// Whether the system will deliver a locally scheduled notification. Provisional
// (quiet delivery to Notification Center) and ephemeral (App Clip) grants post
// too; only an explicit denial or no answer yet means it would be dropped.
func canPostNotifications(_ status: UNAuthorizationStatus) -> Bool {
    switch status {
    case .authorized, .provisional, .ephemeral:
        return true
    case .denied, .notDetermined:
        return false
    @unknown default:
        return false
    }
}

let WEEKLY_REPORT_CATEGORY = "WEEKLY_REPORT_CATEGORY"
// Action identifiers MUST stay in sync with the Android side and with the
// Dart `notificationTapped` parser in `actor.dart` — the delegate sends
// "<notificationId>|<actionId>" to Flutter.
let WEEKLY_REPORT_ACTION_SEE_MORE = "SEE_MORE"
let WEEKLY_REPORT_ACTION_OPT_OUT = "OPT_OUT"

// Registers the action categories of Blokada 6 notifications. iOS replaces
// every category on each call, so all of them are registered here together.
func registerWeeklyReportCategory() {
    let seeMore = UNNotificationAction(
        identifier: WEEKLY_REPORT_ACTION_SEE_MORE,
        title: L10n.notificationWeeklyReportActionSeeMore,
        options: [.foreground]
    )
    let optOut = UNNotificationAction(
        identifier: WEEKLY_REPORT_ACTION_OPT_OUT,
        title: L10n.notificationWeeklyReportActionOptOut,
        options: [.foreground]
    )
    let category = UNNotificationCategory(
        identifier: WEEKLY_REPORT_CATEGORY,
        actions: [seeMore, optOut],
        intentIdentifiers: [],
        options: []
    )
    // No .foreground option: the pause runs with the app in the background,
    // also from the lock screen, so the user can reach the Wi-Fi login page.
    let stuckTunnel = UNNotificationCategory(
        identifier: STUCK_TUNNEL_CATEGORY,
        actions: [
            UNNotificationAction(
                identifier: STUCK_TUNNEL_ACTION_PAUSE,
                title: L10n.notificationStuckTunnelActionPause,
                options: []
            ),
        ],
        intentIdentifiers: [],
        options: []
    )
    UNUserNotificationCenter.current().setNotificationCategories([category, stuckTunnel])
}

struct WeeklyReportPayload: Codable {
    let title: String?
    let body: String?
    let refreshedTitle: String?
    let refreshedBody: String?
    let backgroundLeadMs: Int?

    func toJsonString() -> String? {
        guard let data = try? JSONEncoder().encode(self) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func refreshed() -> WeeklyReportPayload {
        WeeklyReportPayload(
            title: refreshedTitle ?? title ?? "Traffic increased refresh",
            body: refreshedBody ?? body ?? "Your traffic increased by 4% this week (bg)",
            refreshedTitle: refreshedTitle,
            refreshedBody: refreshedBody,
            backgroundLeadMs: backgroundLeadMs ?? WEEKLY_REPORT_BACKGROUND_LEAD_MS
        )
    }

    static func from(json: String?) -> WeeklyReportPayload? {
        guard let json = json, let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(WeeklyReportPayload.self, from: data)
    }
}

// The account rescue copy is composed in Dart (it interpolates the account
// stats and the days left), so the native side only carries it through as a
// JSON body, the same way the weekly report does.
struct AccountRescuePayload: Codable {
    let title: String?
    let body: String?

    static func from(json: String?) -> AccountRescuePayload? {
        guard let json = json, let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(AccountRescuePayload.self, from: data)
    }
}

func mapNotificationToUser(_ id: String, _ body: String?) -> UNMutableNotificationContent {
    let content = UNMutableNotificationContent()
    content.badge = NSNumber(value: 0)

    if id == NOTIF_ACC_EXP {
        content.title = L10n.notificationAccHeader
        content.subtitle = L10n.notificationAccSubtitle
        content.body = L10n.notificationAccBody
    } else if id == NOTIF_LEASE_EXP {
        content.title = L10n.notificationLeaseHeader
        content.subtitle = L10n.notificationVpnExpiredSubtitle
        content.body = L10n.notificationGenericBody
    } else if id == NOTIF_PAUSE || id == NOTIF_STUCK_TUNNEL_REMINDER {
        content.title = L10n.notificationPauseHeader
        content.subtitle = L10n.notificationPauseSubtitle
        content.body = L10n.notificationPauseBody
    } else if id == NOTIF_ONBOARDING {
        content.title = L10n.activatedHeader
        content.subtitle = L10n.dnsprofileNotificationSubtitle
        if ProcessInfo.processInfo.isiOSAppOnMac {
            content.body = "Profile Downloaded -> Blokada -> Install..."
        } else {
            content.body = L10n.dnsprofileNotificationBody
        }
    } else if id == NOTIF_ONBOARDING_FAMILY {
        content.title = L10n.activatedHeader
        content.subtitle = L10n.dnsprofileNotificationSubtitle
        if ProcessInfo.processInfo.isiOSAppOnMac {
            content.body = "Profile Downloaded -> Blokada -> Install..."
        } else {
            content.body = L10n.dnsprofileNotificationBody.replacingOccurrences(of: "Blokada", with: "Blokada Family")
        }
    } else if id == NOTIF_ACC_EXP_FAMILY {
        content.title = L10n.notificationAccHeader
        content.subtitle = L10n.familyNotificationSubtitle
        content.body = L10n.notificationAccBody
    } else if id == NOTIF_SUPPORT_NEWMSG {
        content.title = "New message"
        //content.subtitle = "You got a message from the support"
        content.body = "Tap to see the reply"
        if let body = body, !body.isEmpty {
            content.body = body.count > 32 ? body.prefix(32) + "..." : body
        }
        content.badge = NSNumber(value: 1)
    } else if id == NOTIF_WEEKLY_REPORT {
        guard let payload = WeeklyReportPayload.from(json: body),
              let title = payload.title, !title.isEmpty,
              let notificationBody = payload.body, !notificationBody.isEmpty else {
            // Belt-and-braces: the Dart caller guards on
            // `WeeklyReportEvent.isPostable` so we should never get here. If a
            // stale or malformed payload sneaks through, leave content empty
            // so the scheduling callsite can drop it.
            BlockaLogger.w("Notif", "Dropping weekly report with empty payload")
            content.title = ""
            content.body = ""
            content.userInfo = ["id": id]
            content.sound = .default
            return content
        }
        content.title = title
        content.body = notificationBody
        content.categoryIdentifier = WEEKLY_REPORT_CATEGORY
    } else if id == NOTIF_WEEKLY_REFRESH {
        content.title = "Update your filters"
        content.body = "Tap to update your ad-block filters and stay safe from websites and apps that are most likely to cause you harm."
    } else if id == NOTIF_ACTIVITY_LOGGING_REMINDER {
        content.title = "Privacy Pulse"
        content.body = body ?? "Enable activity logging to receive your weekly Privacy Pulse reports."
    } else if id == NOTIF_ACCOUNT_RESCUE {
        guard let payload = AccountRescuePayload.from(json: body),
              let title = payload.title, !title.isEmpty,
              let notificationBody = payload.body, !notificationBody.isEmpty else {
            // Same belt-and-braces as the weekly report: Dart only schedules
            // this with both fields filled in, so an empty payload means a
            // stale or malformed message and we leave the content empty.
            BlockaLogger.w("Notif", "Dropping account rescue with empty payload")
            content.title = ""
            content.body = ""
            content.userInfo = ["id": id]
            content.sound = .default
            return content
        }
        content.title = title
        content.body = notificationBody
    } else {
        content.title = L10n.notificationGenericHeader
        content.subtitle = L10n.notificationGenericSubtitle
        content.body = L10n.notificationGenericBody
    }

    content.userInfo = ["id": id]
    content.sound = .default
    return content
}

class NotificationCenterDelegateHandler: NSObject, UNUserNotificationCenterDelegate {
    @Injected(\.commands) private var commands

    private let writeNotification: PassthroughSubject<String, Never>

    init(writeNotification: PassthroughSubject<String, Never>) {
        self.writeNotification = writeNotification
    }

    // Push notification arrived (either in foreground or background)
    // Called when a notification received while in foreground
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        BlockaLogger.w("Notif", "Got foreground system callback for a notification")
        writeNotification.send(notification.request.identifier)

        // No notifications while in front
        completionHandler(UNNotificationPresentationOptions(rawValue: 0))
    }

    // Callen when notification is clicked by user
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let userInfo = response.notification.request.content.userInfo

        if let id = userInfo["id"] as? String, id == NOTIF_STUCK_TUNNEL {
            // A tap on the body only opens the app.
            if response.actionIdentifier == STUCK_TUNNEL_ACTION_PAUSE {
                // Calling the completion handler ends the background time, so
                // wait until the app reads paused.
                StuckTunnelPause.shared.pause(done: completionHandler)
            } else {
                completionHandler()
            }
            return
        }

        if let id = userInfo["id"] as? String {
            StartupContext.shared.markNotificationTap(notificationId: id)
            let actionId = response.actionIdentifier
            if actionId == UNNotificationDefaultActionIdentifier {
                commands.execute(.notificationTapped, id)
            } else if actionId == UNNotificationDismissActionIdentifier {
                // user dismissed; nothing to do
            } else {
                // Custom action. Forward `id|actionId` so the Flutter command
                // signature (single string arg) carries both; Dart splits on '|'.
                commands.execute(.notificationTapped, "\(id)|\(actionId)")
            }
        } else {
            print("No custom data found.")
        }

        completionHandler()
    }

}

// Runs the pause from the stuck tunnel prompt, and the reminder after it
// (#381). The prompt comes from the packet tunnel extension, which cannot
// pause by itself: on-demand would restart the tunnel. So the app pauses
// locally first (the network may block the Blokada API too), then reminds the
// user 30 min later that protection is still off, unless they resumed.
final class StuckTunnelPause {
    static let shared = StuckTunnelPause()

    private static let reminderDelay: TimeInterval = 30 * 60
    // Within the ~30 s of background time iOS gives a notification action,
    // with room for a cold start of the app and its Flutter engine.
    private static let pauseTimeout: TimeInterval = 25
    // The app reads paused before it asks iOS to stop the tunnel, so the
    // background time is kept a little longer for that call to go out.
    private static let stopGrace: TimeInterval = 2

    @Injected(\.app) private var app
    @Injected(\.commands) private var commands
    @Injected(\.common) private var common

    private var cancellables = Set<AnyCancellable>()
    private var started = false
    private var reminderRequested = false
    private var reminderScheduled = false
    // The reminder follows only a move from active to paused: while the app
    // starts it can read deactivated before its real status loads.
    private var lastState: AppState?
    private var sawActive = false
    private var pendingDone: (() -> Void)?
    private var pauses = 0

    // Watches the app status to schedule the reminder once the app reads
    // paused, and to cancel it on resume.
    func start() {
        guard !started else { return }
        started = true
        Publishers.CombineLatest(app.appStateHot, app.workingHot)
            .receive(on: RunLoop.main)
            .sink { [weak self] state, working in
                // Reconfiguring also reads as deactivated; wait for it to settle.
                if !working { self?.onAppState(state) }
            }
            .store(in: &cancellables)
    }

    func pause(done: @escaping () -> Void) {
        BlockaLogger.w("StuckTunnel", "Pausing from the stuck tunnel prompt")
        start()
        finish()
        reminderRequested = true
        sawActive = lastState == .Activated
        pendingDone = done
        pauses += 1
        let thisPause = pauses
        commands.execute(.pause, "local")
        DispatchQueue.main.asyncAfter(deadline: .now() + StuckTunnelPause.pauseTimeout) { [weak self] in
            // Not paused by now: iOS ends the background time anyway, and a
            // later unrelated pause must not get this reminder.
            guard let self = self, self.pauses == thisPause else { return }
            // A cold start may pause before the app ever read active; paused
            // by now still earns the reminder.
            if self.reminderRequested && self.lastState == .Paused {
                // Finishes after the stop grace, like the regular path.
                self.scheduleReminder()
                return
            }
            self.reminderRequested = false
            self.finish()
        }
    }

    private func onAppState(_ state: AppState) {
        lastState = state
        switch state {
        case .Activated:
            if reminderRequested {
                // The pause is still on its way.
                sawActive = true
                return
            }
            // Removed on every resume: iOS keeps a reminder scheduled before
            // the app was relaunched, when this flag is false.
            if reminderScheduled { BlockaLogger.w("StuckTunnel", "Resumed, reminder cancelled") }
            reminderScheduled = false
            removeReminder()
        case .Paused, .Deactivated:
            guard reminderRequested, sawActive else { return }
            scheduleReminder()
        case .New:
            break
        }
    }

    private func scheduleReminder() {
        reminderRequested = false
        reminderScheduled = true
        let at = Date().addingTimeInterval(StuckTunnelPause.reminderDelay)
        common.scheduleNotification(id: NOTIF_STUCK_TUNNEL_REMINDER, when: at)
            .sink(onFailure: { err in
                BlockaLogger.e("StuckTunnel", "Could not schedule the paused reminder: \(err)")
            }, onSuccess: { [weak self] in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    // Resumed while it was being scheduled: the resume
                    // found nothing to remove yet.
                    if self.lastState == .Activated && !self.reminderRequested {
                        self.removeReminder()
                        return
                    }
                    BlockaLogger.w("StuckTunnel", "Paused, reminder scheduled")
                }
            })
            .store(in: &cancellables)
        let thisPause = pauses
        DispatchQueue.main.asyncAfter(deadline: .now() + StuckTunnelPause.stopGrace) { [weak self] in
            guard let self = self, self.pauses == thisPause else { return }
            self.finish()
        }
    }

    private func removeReminder() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [NOTIF_STUCK_TUNNEL_REMINDER])
        center.removeDeliveredNotifications(withIdentifiers: [NOTIF_STUCK_TUNNEL_REMINDER])
    }

    private func finish() {
        let done = pendingDone
        pendingDone = nil
        done?()
    }
}
