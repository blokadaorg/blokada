# Protection

## Terms

- Device-wide protection: Blokada-managed DNS/VPN state used outside Safari.
- Essentials: freemium Safari-extension-only protection on supported iOS flows.

## Rules

### Rule: Plus is the only VPN-capable v6 account
Applies to: v6
Intent: Keep VPN access tied to the premium tier.
Rule: Only `plus` accounts are VPN-capable. `cloud` uses DNS/device-wide protection without VPN, and freemium `libre` does not use VPN.
Scope: Entitlement checks, plus/VPN controls, onboarding, troubleshooting.
Non-rules: Any paid account is not automatically VPN-capable.
Verification: Check VPN toggling and status handling for `plus` vs `cloud`.

### Rule: Device-wide DNS protection requires paid v6 entitlement
Applies to: v6
Intent: Prevent freemium users from entering the wrong onboarding path.
Rule: Device-wide DNS protection is for `cloud` and `plus` in Blokada 6. Freemium/Essentials does not use DNS onboarding and does not configure the device DNS profile.
Scope: Power toggle, DNS onboarding, startup checks, permission prompts.
Non-rules: A `libre` account with freemium attributes is not DNS-eligible.
Verification: Check unpause flow for `cloud`/`plus` vs freemium `libre`.

### Rule: DNS onboarding belongs to paid device-wide activation
Applies to: v6
Intent: Show the DNS profile wizard only when it is actually required.
Rule: After successful paid purchase, v6 shows DNS onboarding if private DNS is still missing and the flow is not a restore. On later foreground checks, the app should compare the live DNS setting with the expected Blokada DNS and show the wizard only when the live setting is wrong.
Scope: iOS DNS onboarding, post-purchase flow, foreground relaunch verification.
Non-rules: Freemium activation and generic startup should not trigger DNS onboarding.
Verification: Compare paid first activation, paid restore, matching DNS foreground, and mismatched DNS foreground.

### Rule: Android Private DNS is matched by tag and read live
Applies to: v6, Family (Android)
Intent: Recognise a hand-typed hostname, and pick up the change on return from Settings.
Rule: On Android, any hostname of the form `<tag>.cloud.blokada.org` or `<anything>-<tag>.cloud.blokada.org` counts as this device's DNS (case, spaces and a trailing dot ignored). The native side reads Private DNS live from ConnectivityManager on every check, so returning from Settings is picked up on resume. The setup sheet stays open while the user is in Settings. On return, a matching hostname shows success and closes the sheet; anything else, including a Blokada hostname for another device tag, shows the setup steps. The sheet runs no live DNS probe and has no troubleshooting step. On Android, `start.dart` does not auto-dismiss the sheet when `cloudPermEnabled` flips; the sheet closes itself.
Scope: `PrivateDnsCheck.isAndroidHostnameForTag`, `PrivateDnsSetupVerifier`, `PrivateDnsSheetAndroid`, `PermBinding.getPrivateDnsState`.
Non-rules: iOS still needs an exact URL match including the alias. `cloudPermEnabled` follows the hostname match alone.
Verification: Set a hand-typed hostname for the tag in Settings, return to the app without a cold start, and check the sheet shows success.

### Rule: Power-on fallback depends on entitlement
Applies to: v6
Intent: Keep the power button behavior aligned with what the account can really use.
Rule: Turning protection on does one of three things: `plus`/`cloud` require DNS readiness and enable device-wide protection, freemium validates Safari extension activity and activates Essentials, and true `libre` without freemium opens the paywall.
Scope: Home power toggle, app unpause, onboarding exceptions.
Non-rules: Missing DNS permissions for paid users are not equivalent to freemium extension inactivity.
Verification: Check `AppStartStore._unpauseApp` behavior by account state.

### Rule: A stuck Plus tunnel prompts, never pauses on its own
Applies to: v6 (Android, iOS)
Intent: Get a user online on a captive portal or a network that blocks the VPN, without dropping protection behind their back.
Rule: While the app is `activatedPlus`, the engine polls WireGuard byte counters every 5 s. Once something goes out and nothing comes back for 20 s, it shows one notification with a "Pause protection" action. The action pauses locally first: the app is marked paused, then the VPN stops, then the cloud pause is sent in the background and retried (30 s doubling to 5 min) until it lands, because a captive portal also blocks the app's own API traffic. The pending cloud pause is persisted, so a restart stays paused and startup auto start is skipped. The "Blokada is still paused" reminder is scheduled for 30 min later only once the app reads paused and the tunnel is down. Resuming protection stops the retries, waits for an attempt in flight, and cancels the reminder. At most one prompt per network until protection is resumed (a gateway change does not count as a resume). The prompt is withdrawn when traffic comes back or the tunnel stops. On iOS the packet tunnel extension samples and posts the prompt itself, since it runs while the app is suspended. It cannot pause on its own, because on-demand would restart the tunnel, so the action wakes the app in the background (also from the lock screen, without unlocking) and the app pauses. There the reminder follows the result of the pause command (a paused app reads deactivated, like other reasons), also when a cold start finishes it after the action's background time; a pause that fails to stop the VPN reverts to active and schedules none.
Scope: `StuckTunnelDetector`, `StuckTunnelMonitor`, `StuckTunnelNotification`, `WgTunnel`, iOS `StuckTunnelMonitor.swift` and `StuckTunnelPause`, `AppStartStore.pauseAppLocalFirst`, `PendingCloudPauseValue`.
Non-rules: Handshake age is not a stuck signal: a healthy tunnel reads up to 120 s between rekeys. An idle tunnel is never stuck; idle time before the first unanswered packet does not count. No automatic pause or resume. The normal pause button still pauses the cloud first.
Verification: Point the tunnel at a closed port and make the cloud pause fail: the prompt appears, the action stops the VPN anyway, the cloud pause lands on a later retry, and killing the app before it lands keeps it paused on relaunch. A healthy tunnel under traffic and an idle tunnel never prompt.

## Edge Cases

- Restore flows for paid subscriptions should not immediately force the post-purchase DNS onboarding sheet.
- A DNS mismatch on foreground should surface the wizard over the normal UI and must not be coupled to a blank startup shell.
