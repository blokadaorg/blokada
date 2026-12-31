part of 'lock.dart';

class LockActor with Logging, Actor {
  late final _stage = Core.get<StageStore>();

  late final isLocked = Core.get<IsLocked>();
  late final _hasPin = Core.get<HasPin>();
  late final _existingPin = Core.get<ExistingPin>();

  @override
  onStart(Marker m) async {
    return await log(m).trace("onStart", (m) async {
      _stage.addOn(willEnterBackground, _autoLockOnBackground);
      if (!Core.act.isFamily) await _stage.setShowNavbar(false, m);
      await _load(m);
    });
  }

  _load(Marker m) async {
    return await log(m).trace("load", (m) async {
      await _existingPin.fetch(m);
      _hasPin.now = _existingPin.present != null;
      isLocked.now = _hasPin.now;
      if (isLocked.now) {
        await _stage.showModal(StageModal.lock, m);
      } else {
        if (!Core.act.isFamily) await _stage.setShowNavbar(true, m);
      }
    });
  }

  /// Stores [pin] and locks the app right away, for Settings and auto-lock.
  /// A bad PIN throws [InvalidPinException] and raises no stage modal, so the
  /// caller that took the input has to explain it.
  lock(Marker m, String pin) async {
    return await log(m).trace("lock", (m) async {
      if (isLocked.now) {
        return;
      }

      if (!isValidPin(pin)) throw InvalidPinException();

      await _existingPin.change(m, pin);
      isLocked.now = true;
      _hasPin.now = true;
      if (!Core.act.isFamily) await _stage.setShowNavbar(false, m);
    });
  }

  canUnlock(Marker m, String pin) async {
    return await log(m).trace("canUnlock", (m) async {
      if (_existingPin.present == null) {
        throw Exception("Pin not set");
      }

      if (_existingPin.present != pin) {
        throw Exception("Invalid pin");
      }

      // No crash means the pin is correct
    });
  }

  unlock(Marker m, String pin) async {
    return await log(m).trace("unlock", (m) async {
      await canUnlock(m, pin);

      isLocked.now = false;
      if (!Core.act.isFamily) await _stage.setShowNavbar(true, m);
    });
  }

  /// Stores [pin] without locking, for the lock screen setting a first PIN.
  /// A bad PIN throws [InvalidPinException], as in [lock].
  setLock(Marker m, String pin) async {
    return await log(m).trace("setLock", (m) async {
      if (isLocked.now) {
        return;
      }

      if (!isValidPin(pin)) throw InvalidPinException();

      await _existingPin.change(m, pin);
      _hasPin.now = true;
    });
  }

  removeLock(Marker m) async {
    return await log(m).trace("removeLock", (m) async {
      if (_existingPin.present == null) return;
      final pin = _existingPin.present!;
      await unlock(m, pin);
      await _existingPin.change(m, null);
      _hasPin.now = false;
    });
  }

  autoLock(Marker m) async {
    return await log(m).trace("autoLock", (m) async {
      if (_hasPin.now) {
        await lock(m, _existingPin.present!);
      }
      await _stage.showModal(StageModal.lock, m);
    });
  }

  _autoLockOnBackground(Marker m) async {
    if (_hasPin.now) {
      return await log(m).trace("autoLockOnBackground", (m) async {
        await _stage.setRoute("home", m);
        // Lock before showing: a lock screen still fading out stays only if the
        // app is locked, and showing it again may have to wait for the stage.
        await lock(m, _existingPin.present!);
        await _stage.showModal(StageModal.lock, m);
      });
    }
  }
}
