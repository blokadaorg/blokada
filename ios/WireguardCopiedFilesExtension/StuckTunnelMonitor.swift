//
//  This file is part of Blokada.
//
//  This Source Code Form is subject to the terms of the Mozilla Public
//  License, v. 2.0. If a copy of the MPL was not distributed with this
//  file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
//  Copyright © 2026 Blocka AB. All rights reserved.
//

import Foundation
import Network
import UserNotifications

// Ids shared with the app, which handles the action and the reminder.
let STUCK_TUNNEL_NOTIFICATION_ID = "stuckTunnel"
let STUCK_TUNNEL_CATEGORY = "STUCK_TUNNEL_CATEGORY"
let STUCK_TUNNEL_ACTION_PAUSE = "PAUSE"

// Decides from WireGuard byte counters whether the tunnel passes no traffic:
// something went out and nothing came back for the whole window. Handshake
// age is not used, because a healthy tunnel reads up to 120 s between rekeys.
// Same rule as the Android StuckTunnelDetector (#381).
struct StuckTunnelDetector {
    let windowMs: Int64

    private var lastRx: Int64 = -1
    private var txAtLastRx: Int64 = 0
    private var lastSampleMs: Int64 = 0

    // Start of the unanswered window, or -1 while nothing waits for a reply.
    private var unansweredSinceMs: Int64 = -1

    init(windowMs: Int64 = 20_000) {
        self.windowMs = windowMs
    }

    // Returns true when the tunnel counts as stuck after this sample.
    mutating func sample(rx: Int64, tx: Int64, nowMs: Int64) -> Bool {
        let previousSampleMs = lastSampleMs
        lastSampleMs = nowMs
        // Counters going down means a new tunnel, so start over.
        if lastRx < 0 || rx != lastRx || tx < txAtLastRx {
            lastRx = rx
            txAtLastRx = tx
            unansweredSinceMs = -1
            return false
        }
        if tx == txAtLastRx { return false }
        // The first unanswered bytes left after the previous sample.
        if unansweredSinceMs < 0 { unansweredSinceMs = previousSampleMs }
        return nowMs - unansweredSinceMs >= windowMs
    }
}

// Watches the Plus tunnel from inside the packet tunnel extension and offers
// to pause protection when the network blocks it (a hotel or airport Wi-Fi
// login page, a firewall). Without it the phone just has no internet, with no
// hint why (#381).
//
// It runs here because the extension keeps running while the app is
// suspended, and it posts the notification itself. It never pauses on its
// own: on-demand would restart the tunnel, and a false positive must not drop
// protection. The pause runs in the app, from the notification action.
final class StuckTunnelMonitor {
    private static let pollSeconds = 5

    private let queue = DispatchQueue(label: "net.blocka.stuck-tunnel")
    private let readCounters: (@escaping (Data?) -> Void) -> Void
    private var timer: DispatchSourceTimer?
    private var pathMonitor: NWPathMonitor?
    private var detector = StuckTunnelDetector()

    // Underlying networks already prompted on in this tunnel run, so a user
    // who ignores the prompt is not asked again on the same network.
    private var promptedOn = Set<String>()
    private var network = ""
    private var promptShown = false
    private var blockedLogged = false
    // Bumped on every healthy sample and on stop, so a notification settings
    // check that answers late cannot post a prompt that no longer applies.
    private var sampleEpoch = 0
    // Identifies the latest prompt, so a failed post only undoes its own state.
    private var promptGeneration = 0

    // `readCounters` returns the WireGuard UAPI config text, or nil when the
    // tunnel is shut down.
    init(readCounters: @escaping (@escaping (Data?) -> Void) -> Void) {
        self.readCounters = readCounters
    }

    func start() {
        queue.async {
            self.stopLocked()
            self.detector = StuckTunnelDetector()
            self.promptedOn.removeAll()
            self.blockedLogged = false

            let paths = NWPathMonitor()
            paths.pathUpdateHandler = { [weak self] path in self?.onPath(path) }
            paths.start(queue: self.queue)
            self.pathMonitor = paths

            let t = DispatchSource.makeTimerSource(queue: self.queue)
            let poll = DispatchTimeInterval.seconds(StuckTunnelMonitor.pollSeconds)
            t.schedule(deadline: .now() + poll, repeating: poll)
            t.setEventHandler { [weak self] in self?.poll() }
            t.resume()
            self.timer = t
        }
    }

    func stop() {
        queue.async {
            self.stopLocked()
            self.hidePrompt()
        }
    }

    private func stopLocked() {
        sampleEpoch += 1
        timer?.cancel()
        timer = nil
        pathMonitor?.cancel()
        pathMonitor = nil
    }

    // Identifies the underlying network, without the tunnel's own interface.
    private func onPath(_ path: NWPath) {
        let interfaces = path.availableInterfaces
            .filter { $0.type != .other }
            .map { $0.name }
        let gateways = path.gateways.map { "\($0)" }
        network = (interfaces + gateways).joined(separator: ",")
    }

    private func poll() {
        readCounters { [weak self] data in
            guard let self = self else { return }
            self.queue.async {
                guard self.timer != nil else { return }
                guard let data = data, let uapi = String(data: data, encoding: .utf8) else { return }
                let (rx, tx) = StuckTunnelMonitor.parseCounters(uapi)
                let now = Int64(Date().timeIntervalSince1970 * 1000)
                self.onSample(stuck: self.detector.sample(rx: rx, tx: tx, nowMs: now))
            }
        }
    }

    static func parseCounters(_ uapi: String) -> (Int64, Int64) {
        var rx: Int64 = 0
        var tx: Int64 = 0
        for line in uapi.split(separator: "\n") {
            let kv = line.split(separator: "=", maxSplits: 1)
            guard kv.count == 2 else { continue }
            if kv[0] == "rx_bytes" { rx += Int64(kv[1]) ?? 0 }
            if kv[0] == "tx_bytes" { tx += Int64(kv[1]) ?? 0 }
        }
        return (rx, tx)
    }

    private func onSample(stuck: Bool) {
        if !stuck {
            sampleEpoch += 1
            hidePrompt()
            return
        }
        if promptShown || promptedOn.contains(network) { return }
        let network = self.network
        let epoch = sampleEpoch

        UNUserNotificationCenter.current().getNotificationSettings { settings in
            self.queue.async {
                guard self.timer != nil, !self.promptShown, epoch == self.sampleEpoch else { return }
                switch settings.authorizationStatus {
                case .authorized, .provisional, .ephemeral:
                    self.showPrompt(network)
                default:
                    // Retried on later samples, so allowing notifications still works.
                    if !self.blockedLogged {
                        NELogger.w("StuckTunnel: tunnel passes no traffic, notifications not allowed")
                    }
                    self.blockedLogged = true
                }
            }
        }
    }

    private func showPrompt(_ network: String) {
        NELogger.w("StuckTunnel: tunnel passes no traffic, offering to pause")
        promptedOn.insert(network)
        promptShown = true
        promptGeneration += 1
        let generation = promptGeneration

        let content = UNMutableNotificationContent()
        content.title = StuckTunnelMonitor.tr("notification stuck tunnel header", "No internet through Blokada Plus")
        content.body = StuckTunnelMonitor.tr(
            "notification stuck tunnel body",
            "This network may be blocking the VPN, for example a Wi-Fi login page at a hotel or airport. Pause protection to get online."
        )
        content.categoryIdentifier = STUCK_TUNNEL_CATEGORY
        content.userInfo = ["id": STUCK_TUNNEL_NOTIFICATION_ID]
        let request = UNNotificationRequest(identifier: STUCK_TUNNEL_NOTIFICATION_ID, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            if let error = error {
                NELogger.e("StuckTunnel: could not post the prompt: \(error)")
                // Not shown, so a later stuck sample may try again.
                self.queue.async {
                    guard self.promptGeneration == generation else { return }
                    self.promptedOn.remove(network)
                    self.promptShown = false
                }
            }
        }
    }

    // Withdrawn once traffic comes back or the tunnel stops: the advice no
    // longer applies.
    private func hidePrompt() {
        guard promptShown else { return }
        promptShown = false
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [STUCK_TUNNEL_NOTIFICATION_ID])
    }

    // The strings ship in the containing app, two levels above this appex.
    private static let appBundle: Bundle = {
        let url = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        return Bundle(url: url) ?? Bundle.main
    }()

    private static func tr(_ key: String, _ fallback: String) -> String {
        return appBundle.localizedString(forKey: key, value: fallback, table: "Ui")
    }
}
