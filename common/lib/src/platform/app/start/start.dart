import 'package:common/src/features/modal/domain/modal.dart';
import 'package:common/src/features/payment/domain/payment.dart';
import 'package:common/src/features/safari/domain/safari.dart';
import 'package:common/src/core/core.dart';
import 'package:common/src/platform/app/channel.pg.dart';
import 'package:common/src/platform/stage/channel.pg.dart';
import 'package:common/src/platform/stage/stage.dart';
import 'package:common/src/features/plus/domain/plus.dart';
import 'package:common/src/util/mobx.dart';
import 'package:mobx/mobx.dart';

import '../../account/account.dart';
import '../../account/api.dart';
import '../../device/device.dart';
import '../../perm/perm.dart';
import '../app.dart';

part 'start.g.dart';

const String _keyTimer = "app:pause";
const String _keyAutoStart = "app:autoStart";
const String _keyCloudPause = "app:cloudPause";

/// Set while a pause is done on this device but not yet on the cloud (#381).
/// Persisted: Android may kill the app once the VPN is down, and a restart
/// that reads the still-active cloud device would turn the VPN back on.
class PendingCloudPauseValue extends BoolPersistedValue {
  PendingCloudPauseValue() : super("app:pending_cloud_pause");
}

class AccountTypeException implements Exception {}

class OnboardingException implements Exception {}

class AppStartStore = AppStartStoreBase with _$AppStartStore;

abstract class AppStartStoreBase with Store, Logging, Actor {
  late final _app = Core.get<AppStore>();
  late final _scheduler = Core.get<Scheduler>();
  late final _device = Core.get<DeviceStore>();
  late final _account = Core.get<AccountStore>();
  late final _plus = Core.get<PlusActor>();
  late final _permStore = Core.get<PlatformPermActor>();
  late final _payment = Core.get<PaymentActor>();
  late final _modal = Core.get<CurrentModalValue>();
  late final _stage = Core.get<StageStore>();
  late final _ping = Core.get<BlockawebPingValue>();
  late final _pendingCloudPause = Core.get<PendingCloudPauseValue>();

  AppStartStoreBase() {
    _app.addOn(appStatusChanged, onAppStatus);
  }

  onRegister() {
    Core.register<AppStartStore>(this as AppStartStore);
    Core.register<PendingCloudPauseValue>(PendingCloudPauseValue());
    reactionOnStore((_) => _device.pausedForSeconds, _rescheduleUnpause);
  }

  bool _paused = false;
  bool _cloudPermEnabled = false;
  bool _cloudPermCheckSettled = false;
  bool _plusPermEnabled = false;
  bool _didShowForegroundDnsOnboarding = false;

  // Mirrors PendingCloudPauseValue, loaded once in startApp, so the normal
  // pause and unpause paths never wait on persistence.
  bool _pending = false;

  // Unpauses in progress (they can overlap), so the cloud pause job neither
  // starts nor re-arms behind any of them.
  int _unpausing = 0;

  // The cloud pause attempt in flight, so an unpause can wait for it.
  Future<void>? _cloudPauseInFlight;
  Duration _cloudPauseRetryDelay = _cloudPauseRetryMin;
  static const _cloudPauseRetryMin = Duration(seconds: 30);
  static const _cloudPauseRetryMax = Duration(minutes: 5);

  @observable
  Duration? pausedFor;

  @observable
  DateTime? pausedUntil;

  @computed
  Duration? get pausedForAccurate {
    if (pausedUntil == null) return null;
    final remaining = pausedUntil!.difference(DateTime.now());
    return remaining.isNegative ? null : remaining;
  }

  _rescheduleUnpause(_) {
    if (_device.pausedForSeconds > 0) {
      pausedFor = Duration(seconds: _device.pausedForSeconds);
      pausedUntil = DateTime.now().add(pausedFor!);
      _scheduler.addOrUpdate(
        Job(_keyTimer, Markers.timer, before: pausedUntil!, callback: unpauseApp),
      );
    } else {
      _scheduler.stop(Markers.timer, _keyTimer);
      pausedFor = null;
      pausedUntil = null;
    }
  }

  onAppStatus(Marker m) async {
    if (_app.status.isActive()) {
      _paused = false;
    } else if (_app.status.isInactive()) {
      _paused = true;
    }

    if (Core.act.isFamily) return;
    if (!_account.type.isActive()) return;

    // If cloud onboard has just changed
    if (_cloudPermEnabled != _app.conditions.cloudPermEnabled) {
      _cloudPermEnabled = _app.conditions.cloudPermEnabled;

      if (_app.conditions.cloudPermEnabled) {
        // Auto-dismiss the DNS onboard sheet now that DNS is correctly
        // configured. BottomManagerSheet listens for null transitions and
        // pops the active sheet. On Android the sheet first verifies that DNS
        // really goes through Blokada, then closes itself or shows help.
        if (!Core.act.isAndroid && _modal.present == Modal.onboardPrivateDns) {
          await _modal.change(m, null);
        }
        if (_device.cloudEnabled == true) {
          // Just got the perms, auto start the app
          await _scheduler.addOrUpdate(
            Job(
              _keyAutoStart,
              Markers.ui,
              before: DateTime.now().add(const Duration(seconds: 1)), // Wait a bit at startup
              callback: _autoStart,
            ),
          );
        }
      } else {
        // Just lost the perms, show the perms screen
        _modal.change(m, Modal.onboardPrivateDns);
      }
      return;
    }

    if (_cloudPermCheckSettled != _app.conditions.cloudPermCheckSettled) {
      _cloudPermCheckSettled = _app.conditions.cloudPermCheckSettled;

      if (!_cloudPermCheckSettled) {
        _didShowForegroundDnsOnboarding = false;
        return;
      }

      if (_didShowForegroundDnsOnboarding) return;
      if (_app.conditions.cloudPermEnabled) return;
      if (!_stage.route.isForeground() || !_stage.route.isMainRoute()) return;
      if (_device.cloudEnabled != true) return;
      if (!_app.conditions.accountIsCloud) return;

      _didShowForegroundDnsOnboarding = true;
      if (_modal.present != Modal.onboardPrivateDns) {
        await _modal.change(m, Modal.onboardPrivateDns);
      }
      return;
    }

    // If plus onboard has just changed
    if (_plusPermEnabled != _app.conditions.plusPermEnabled) {
      _plusPermEnabled = _app.conditions.plusPermEnabled;

      if (_app.conditions.plusPermEnabled &&
          _app.conditions.accountIsPlus &&
          !_app.status.isWorking()) {
        // Just got the perms, show the location selection screen
        await log(m).trace("autoLocationAfterPerms", (m) async {
          // TODO: replace with new modal approach
          await _stage.showModal(StageModal.plusLocationSelect, m);
        });
      }
      return;
    }
  }

  @action
  Future<void> startApp(Marker m) async {
    return await log(m).trace("startApp", (m) async {
      log(m).i("Start at: ${DateTime.now()}");

      // TODO: get rid of this start procedure, we start in modules.dart now
      // Before init starts, so the status never reads active from the cloud
      // device while a local pause is still pending there.
      await _loadPending(m);
      if (_pending) {
        log(m).i("Restoring a pause still pending on the cloud");
        _paused = true;
        await _app.appPaused(true, m);
        await _scheduleCloudPause(m, immediate: true);
      }
      await _app.initStarted(m);
      await _app.initCompleted(m);
    });
  }

  @action
  Future<void> pauseAppUntil(Duration duration, Marker m) async {
    return await log(m).trace("pauseAppUntil", (m) async {
      // Already paused on this device; the cloud job finishes the pause.
      if (_pending) return;
      try {
        await _app.reconfiguring(m);
        await _pauseApp(m, pauseDuration: duration);
        _paused = true;
        await _app.appPaused(true, m);
      } catch (e) {
        _paused = false;
        await _app.appPaused(false, m);
      }
    });
  }

  @action
  Future<void> pauseAppIndefinitely(Marker m) async {
    return await log(m).trace("pauseAppIndefinitely", (m) async {
      // Already paused on this device; the cloud job finishes the pause.
      if (_pending) return;
      try {
        await _app.reconfiguring(m);
        await _pauseApp(m);
        if (!Core.act.isFamily) await _plus.reactToAppPause(false, m);
        _paused = true;
        await _app.appPaused(true, m);
      } catch (e) {
        _paused = false;
        await _app.appPaused(false, m);
      }
    });
  }

  /// Pauses from the Android stuck tunnel prompt (#381), where the network may
  /// not reach the cloud API (captive portal). Unlike [pauseAppIndefinitely],
  /// which stops the VPN only after the cloud accepts the pause, this stops
  /// the VPN first and pauses the cloud in the background, retrying until it
  /// lands. Returns once the VPN is stopping, without waiting for the cloud.
  /// Not an @action: it changes no observable, and keeps start.g.dart as is.
  Future<void> pauseAppLocalFirst(Marker m) async {
    return await log(m).trace("pauseAppLocalFirst", (m) async {
      if (Core.act.isFamily || !_app.conditions.accountIsPlus) {
        return await pauseAppIndefinitely(m);
      }
      if (_pending) return;

      // Paused before the VPN stops: with the cloud still enabled, a VPN-down
      // status would otherwise read activatedCloud and bring Plus back up.
      await _setPending(m, true);
      _paused = true;
      await _app.appPaused(true, m);
      try {
        await _plus.reactToAppPause(false, m);
      } catch (e) {
        await _setPending(m, false);
        _paused = false;
        await _app.appPaused(false, m);
        rethrow;
      }
      _cloudPauseRetryDelay = _cloudPauseRetryMin;
      await _scheduleCloudPause(m, immediate: true);
    });
  }

  // Loads the persisted flag once. Startup can auto start before startApp,
  // so both wait on the same load.
  Future<bool>? _pendingLoad;

  // Callers read [_pending] after it: it is current, the load result is not.
  Future<void> _loadPending(Marker m) {
    // A failed load is not cached, so the next caller fetches again.
    return _pendingLoad ??= _pendingCloudPause.fetch(m).then((it) => _pending = it).catchError((
      Object e,
    ) {
      _pendingLoad = null;
      throw e;
    });
  }

  // A pause pending on the cloud still reads as cloud enabled; the user
  // paused, so do not auto start.
  Future<bool> _autoStart(Marker m) async {
    await _loadPending(m);
    if (_pending) return false;
    return await unpauseApp(m);
  }

  // Setting is saved first: if the save fails the pause does not start, so
  // memory and storage cannot disagree. Clearing is best effort: a resume
  // must not fail over it, and a stale saved flag only replays a pause the
  // cloud already has or retries one that never landed.
  Future<void> _setPending(Marker m, bool pending) async {
    if (_pending == pending) return;
    if (pending) {
      await _pendingCloudPause.change(m, true);
      _pending = true;
      return;
    }
    _pending = false;
    try {
      await _pendingCloudPause.change(m, false);
    } catch (e) {
      log(m).w("Could not clear the pending cloud pause: $e");
    }
  }

  Future<void> _scheduleCloudPause(Marker m, {bool immediate = false}) async {
    await _scheduler.addOrUpdate(
      Job(
        _keyCloudPause,
        m,
        before: DateTime.now().add(immediate ? Duration.zero : _cloudPauseRetryDelay),
        callback: _cloudPauseJob,
      ),
      immediate: immediate,
    );
  }

  // Catches its own errors: a throwing job stops after a few scheduler retries.
  Future<bool> _cloudPauseJob(Marker m) async {
    if (!_paused || !_pending || _unpausing > 0) return false;
    final attempt = _pauseApp(m);
    _cloudPauseInFlight = attempt;
    try {
      await attempt;
      await _setPending(m, false);
      log(m).i("Cloud pause landed");
    } catch (e) {
      // An unpause that started meanwhile owns the cloud state now.
      if (_unpausing > 0) return false;
      log(m).w("Cloud pause failed, retrying in $_cloudPauseRetryDelay: $e");
      await _scheduleCloudPause(m);
      final next = _cloudPauseRetryDelay * 2;
      _cloudPauseRetryDelay = next > _cloudPauseRetryMax ? _cloudPauseRetryMax : next;
    } finally {
      if (identical(_cloudPauseInFlight, attempt)) _cloudPauseInFlight = null;
    }
    return false;
  }

  /// Ends a pause, also as the scheduler's job when a timed one runs out. On a
  /// failure, as without a network, the app is again what it was before: left at
  /// `reconfiguring` it would show progress with nothing to tap.
  @action
  Future<bool> unpauseApp(Marker m) async {
    await log(m).trace("unpauseApp", (m) async {
      final wasPausedFor = pausedFor;
      final wasPausedUntil = pausedUntil;
      // A late cloud pause after this unpause would leave the cloud paused
      // under an active app: stop retrying and let an attempt in flight end.
      _unpausing++;
      await _scheduler.stop(m, _keyCloudPause);
      final inFlight = _cloudPauseInFlight;
      if (inFlight != null) {
        try {
          await inFlight;
        } catch (_) {
          // Its failure is handled by the job; only its end matters here.
        }
      }
      if (_pending) {
        // A failed attempt may have paused the cloud before its refresh
        // failed, leaving the cached state enabled and the enable below a
        // no-op. Refresh first; offline, the cloud most likely never paused.
        try {
          await _device.fetch(m, force: true);
        } catch (e) {
          log(m).w("Could not refresh the device before resuming: $e");
        }
      }
      try {
        pausedFor = null;
        pausedUntil = null;
        await _app.reconfiguring(m);
        await _unpauseApp(m);
        if (!Core.act.isFamily) await _plus.reactToAppPause(true, m);
        _paused = false;
        await _app.appPaused(false, m);
        await _setPending(m, false);
      } on AccountTypeException {
        try {
          await _payment.openPaymentScreen(m);

          // Delay to show in-progress until payment sheet loads
          // MARK1
          // Freemium flow works better without this delay
          if (!_app.conditions.accountIsFreemium) {
            log(m).i("Delay wait for payment screen");
            await sleepAsync(const Duration(seconds: 3));
          }
          await _app.appPaused(true, m);
        } catch (e) {
          await _app.appPaused(true, m);
          rethrow;
        }
      } on OnboardingException {
        await _app.appPaused(true, m);
        _permStore.askNotificationPermissions(m); // V6 only
        rethrow;
      } catch (e) {
        try {
          await _permStore.syncPerms(m);
        } finally {
          if (!Core.act.isFamily) {
            // The scheduler still ends a pause that has time left, unless the
            // cloud ended it before the VPN failed.
            if (_device.pausedForSeconds > 0 &&
                wasPausedUntil != null &&
                wasPausedUntil.isAfter(DateTime.now())) {
              pausedFor = wasPausedFor;
              pausedUntil = wasPausedUntil;
            }
            // Read now: another unpause may have succeeded meanwhile.
            await _app.appPaused(_app.conditions.appPaused, m);
          }
        }
        rethrow;
      } finally {
        _unpausing--;
        // Still paused once the last unpause ended (it failed): keep pausing
        // the cloud.
        if (_unpausing == 0 && _pending) await _scheduleCloudPause(m);
      }
    });
    return false;
  }

  @action
  Future<void> toggleApp(Marker m, {Duration? duration}) async {
    return await log(m).trace("toggleApp", (m) async {
      if (_app.status == AppStatus.initFail) {
        await startApp(m);
      } else if (_paused) {
        await unpauseApp(m);
      } else if (duration != null) {
        await pauseAppUntil(duration, m);
      } else {
        await pauseAppIndefinitely(m);
      }
    });
  }

  Future<void> _pauseApp(Marker m, {Duration? pauseDuration}) async {
    await _device.setCloudEnabled(m, false, pauseDuration: pauseDuration);
  }

  Future<void> _unpauseApp(Marker m) async {
    if (_account.type == AccountType.libre) {
      if (_account.isFreemium) {
        final pingData = await _ping.fetch(m, force: true);
        if (!_ping.isPingValidAndActive(pingData)) {
          if (_shouldShowEssentialsOnboardBeforePaywall()) {
            await _modal.change(m, Modal.onboardSafari);
            throw OnboardingException();
          }
          throw AccountTypeException();
        }
        await _app.freemiumActivated(m, true);
        return;
      } else {
        throw AccountTypeException();
      }
    } else if (!_permStore.isPrivateDnsEnabledFor(_device.deviceTag)) {
      throw OnboardingException();
      // } else if (_account.type == AccountType.plus && _permVpn.present != true) {
      //   throw OnboardingException();
    }
    await _device.setCloudEnabled(m, true);
  }

  bool _shouldShowEssentialsOnboardBeforePaywall() {
    if (!Core.act.isIos || !_account.isFreemium) return false;
    final order =
        _account.account?.jsonAccount.getEssentialsOnboardingOrder() ??
        EssentialsOnboardingOrder.afterPaywall;
    return order == EssentialsOnboardingOrder.beforePaywall;
  }
}
