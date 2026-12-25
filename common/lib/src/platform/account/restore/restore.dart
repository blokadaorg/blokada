import 'dart:async';

import 'package:common/src/core/core.dart';
import 'package:common/src/platform/account/account.dart';
import 'package:common/src/platform/account/restore/channel.pg.dart';

/// The platform side of the restore key, behind an interface so tests and
/// platforms without it can swap in [NoOpAccountRestoreChannel].
mixin AccountRestoreChannel {
  Future<String?> doGetRestoreKey();
  Future<void> doSetRestoreKey(String accountId);
  Future<void> doClearRestoreKey();
}

/// The real Credential Manager behind the Pigeon channel. Only the production
/// Android app uses it, since only there can a restore key exist.
class PlatformAccountRestoreChannel with AccountRestoreChannel {
  late final _platform = AccountRestoreOps();

  @override
  Future<String?> doGetRestoreKey() => _platform.doGetRestoreKey();

  @override
  Future<void> doSetRestoreKey(String accountId) => _platform.doSetRestoreKey(accountId);

  @override
  Future<void> doClearRestoreKey() => _platform.doClearRestoreKey();
}

/// Used where there is no restore key: iOS keeps the account in the keychain,
/// and tests and the mocked build must not reach the device's credential store.
class NoOpAccountRestoreChannel with AccountRestoreChannel {
  @override
  Future<String?> doGetRestoreKey() async => null;

  @override
  Future<void> doSetRestoreKey(String accountId) async {}

  @override
  Future<void> doClearRestoreKey() async {}
}

/// AccountRestoreKey
///
/// Keeps an Android restore key (Restore Credentials) holding the ID of the
/// active account, so a user moving to a new phone opens the app on their old
/// account even when Auto Backup is off or did not run. Auto Backup of the
/// stored account stays the first path; the key is read only when a fresh
/// install has no account stored (see AccountRefreshStore.init).
///
/// The key is written only for an active account, since an inactive one is
/// not worth restoring over a new one. It is removed when the account is
/// replaced by an inactive one, so the replaced account does not come back on
/// the next new device. A replacement by another active account rewrites it.
///
/// Platform calls never block the account flows that trigger them: they run
/// one at a time in the background, and their failures are only logged.
class AccountRestoreKey with Logging, Actor {
  late final _store = Core.get<AccountStore>();
  late final _channel = Core.get<AccountRestoreChannel>();

  /// How long startup waits for the key before creating a new account. Play
  /// services answers locally, so this only bounds a stuck provider.
  static const readTimeout = Duration(seconds: 10);

  Future<void> _queue = Future.value();

  @override
  onCreate(Marker m) async {
    _store.addOn(accountChanged, onAccountChanged);
    _store.addOn(accountIdChanged, onAccountIdChanged);
  }

  /// Covers restore by ID, purchases and the launch load of a stored account.
  Future<void> onAccountChanged(Marker m) async {
    final account = _store.account;
    if (account == null || !account.type.isActive()) return;
    _enqueue("set", m, () => _channel.doSetRestoreKey(account.id));
  }

  /// An account replaced by an inactive one (a new account after the old one
  /// became invalid, or a restore of an inactive ID) must not be restored later.
  Future<void> onAccountIdChanged(Marker m) async {
    final account = _store.account;
    if (account != null && account.type.isActive()) return;
    _enqueue("clear", m, () => _channel.doClearRestoreKey());
  }

  /// Keeps the key in step with the account at the end of startup. A launch
  /// that resolves the account without an accountChanged event (a process
  /// first started in the background) would otherwise never write it.
  Future<void> sync(Marker m) async {
    await onAccountChanged(m);
  }

  /// Returns the account ID from the restore key, or null when there is none
  /// or it cannot be read. Never throws: a missing key must not stop startup.
  Future<AccountId?> read(Marker m) async {
    return await log(m).trace("restoreKeyRead", (m) async {
      try {
        final raw = await _channel.doGetRestoreKey().timeout(readTimeout);
        final id = raw?.toLowerCase().trim();
        if (id == null || !_validId.hasMatch(id)) {
          log(m).pair("restoreKey", id == null ? "none" : "invalid");
          return null;
        }
        log(m).pair("restoreKey", "found");
        return id;
      } catch (e) {
        log(m).w("could not read restore key: $e");
        return null;
      }
    });
  }

  /// Removes a key whose account could not be restored, waiting for it so a
  /// new account created right after cannot be overwritten by a late clear.
  /// The wait is bounded like [read]: startup must not hang on a stuck
  /// provider, and any later write still queues behind this clear.
  Future<void> clear(Marker m) async {
    _enqueue("clear", m, () => _channel.doClearRestoreKey());
    try {
      await _queue.timeout(readTimeout);
    } on TimeoutException {
      log(m).w("restore key clear still pending, continuing startup");
    }
  }

  void _enqueue(String name, Marker m, Future<void> Function() op) {
    _queue = _queue.then((_) async {
      try {
        await op();
        log(m).pair("restoreKey", name);
      } catch (e) {
        log(m).w("restore key $name failed: $e");
      }
    });
  }

  /// Account IDs are 12 lowercase letters and digits; anything else in a key
  /// was not written by this app.
  static final _validId = RegExp(r"^[a-z0-9]{12}$");
}
