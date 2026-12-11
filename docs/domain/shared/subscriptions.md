# Subscriptions And Entitlements

## Terms

- Account type: `libre`, `cloud`, `plus`, or `family`.
- Freemium: attribute-based entitlement overlay, not a separate account type.

## Rules

### Rule: Account type decides flavor compatibility
Applies to: shared
Intent: Prevent cross-flavor account acceptance.
Rule: Blokada 6 accepts `libre`, `cloud`, and `plus`. Blokada Family accepts `family` and `libre` only.
Scope: Login, restore, purchase result handling, entitlement checks.
Non-rules: A valid paid account in one flavor is not valid in the other flavor.
Verification: Check accepted account types per flavor.

### Rule: Freemium overlays an account instead of replacing its type
Applies to: shared
Intent: Keep rollout entitlements separate from paid tiers.
Rule: Freemium is stored as account attributes such as `freemium` and `freemium_youtube_until`; it can coexist with paid account types.
Scope: Account payloads and entitlement evaluation.
Non-rules: Freemium does not create a new account type and does not grant DNS/VPN just because the account is otherwise `libre`.
Verification: Check attribute presence independently from `type`.

### Rule: Active, inactive, expiring, and expired are distinct states
Applies to: shared
Intent: Avoid collapsing different user-visible states into one status.
Rule: `inactive` means the product is not currently in an active protected state; `expired` means a previously active subscription reached its end; `expiring` is the pre-expiry warning window.
Scope: Status text, paywall logic, expiry UI, extension state mapping.
Non-rules: `inactive` does not prove that the subscription expired.
Verification: Check current protection state separately from expiry timestamp.

### Rule: Entitlements grant different protection paths
Applies to: shared
Intent: Prevent reasonable-looking but wrong fallback behavior.
Rule: `plus` grants VPN-capable protection in Blokada 6 and still counts as DNS-capable for device-wide blocking. `cloud` grants DNS/device-wide protection only. `family` grants Family DNS/device-wide protection only in the Family app. Freemium `libre` on supported iOS flows grants Safari-extension-based Essentials only.
Scope: Paywall outcomes, home state derivation, onboarding choice, feature gating.
Non-rules: A non-`libre` account is not automatically VPN-capable in every flavor.
Verification: Compare app status resolution and onboarding behavior across account types.

### Rule: Expiry downgrade is one-way until a new upgrade
Applies to: shared
Intent: Keep expiry UX stable and avoid repeated downgrade handling.
Rule: When a paid account expires it falls back to `libre`; the "account expired" dialog is shown once for that expiry and is reset only by a later upgrade.
Scope: Account refresh, downgrade UX, plus cleanup.
Non-rules: Reopening the app alone should not reshow the same expiry dialog.
Verification: Check downgrade from paid to `libre`, then verify upgrade resets the expiry-seen state.

### Rule: Restore without an active entitlement explains itself and keeps the paywall open
Applies to: shared
Intent: A restore that silently does nothing reads as a broken button.
Rule: A paywall restore runs checkout only when the restored Adapty profile has an active access level. Otherwise it shows one "no active purchase" dialog over the paywall and leaves the paywall open so the user can buy.
Scope: Paywall restore handling.
Non-rules: This is not a restore failure; the "restore failed" modal is for errors from the store, and it closes the paywall. Lapsed access levels do not prove this store account bought before: the profile is tied to the Blokada account, so expired and never-bought share one message.
Verification: Restore on a store account with no purchase; check the dialog shows and the paywall stays open.

### Rule: A new Android phone comes back on the old account
Applies to: shared (Android only)
Intent: Moving phones must not land a paying user on a new account and the paywall.
Rule: Android keeps a restore key (Restore Credentials) holding the ID of the active account. A launch that finds no stored account reads the key before creating one and silently loads that account through the same API and flavor checks as a restore by ID. The key is rewritten when another active account replaces the current one and removed when an inactive one does, or when its account no longer loads.
Scope: First launch, restore by ID, purchase, account replacement.
Non-rules: Auto Backup of the stored account stays the first path; the key is only read when nothing is stored. An inactive account never writes a key, but an expired account that still holds one is restored. iOS has no restore key.
Verification: Android Studio Backup and Restore (Cloud and Device to Device) with Auto Backup data excluded; the fresh install opens on the old account.

## Identity Notes

- Payment-provider identity should only be attached to an account after that account has been active before. This avoids creating duplicate purchase-provider profiles for brand-new users.
- Bootstrap identity is account-bound. A cached `deviceTag` or alias may be restored only when the current account ID matches; otherwise it must be discarded rather than reused across accounts.
