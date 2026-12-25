import 'dart:async';

import 'package:common/src/features/lock/domain/lock.dart';
import 'package:common/src/shared/navigation.dart';
import 'package:common/src/shared/ui/theme.dart';
import 'package:common/src/features/lock/ui/circles.dart';
import 'package:common/src/features/lock/ui/keypad.dart';
import 'package:common/src/features/modal/ui/blur_background.dart';
import 'package:common/src/core/core.dart';
import 'package:common/src/platform/stage/stage.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:slide_to_act_reborn/slide_to_act_reborn.dart';

class LockScreen extends StatefulWidget {
  const LockScreen({Key? key}) : super(key: key);

  @override
  State<StatefulWidget> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver, Logging, Disposables {
  final _stage = Core.get<StageStore>();

  final _lock = Core.get<LockActor>();
  final _isLocked = Core.get<IsLocked>();
  final _hasPin = Core.get<HasPin>();

  int _digitsEntered = 0;
  bool _showHeaderIcon = false;
  bool _dismissing = false;
  String? _pinEntered;
  String? _pinConfirmed;
  int _wrongAttempts = 0;

  final KeypadController _keypadCtrl = KeypadController();

  late final AnimationController _ctrlShake;
  late final Animation<Offset> _animShake;

  final GlobalKey<BlurBackgroundState> bgStateKey = GlobalKey();
  final GlobalKey<SlideActionState> _slideUnlockKey = GlobalKey();

  @override
  void initState() {
    super.initState();

    disposeLater(_hasPin.onChange.listen(rebuild));
    disposeLater(_isLocked.onChange.listen(rebuild));
    disposeLater(_isLocked.onChange.listen((it) {
      if (it.now) _stayLocked();
    }));
    WidgetsBinding.instance.addObserver(this);

    _ctrlShake = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 200))
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          _ctrlShake.reset();
        }
      });
    disposeLater(_ctrlShake);

    _animShake = TweenSequence(
      <TweenSequenceItem<Offset>>[
        TweenSequenceItem<Offset>(
          tween: Tween<Offset>(
            begin: Offset.zero,
            end: const Offset(0.03, 0.0),
          )..chain(CurveTween(curve: Curves.linear)),
          weight: 1.0,
        ),
        TweenSequenceItem<Offset>(
          tween: Tween<Offset>(
            begin: const Offset(0.03, 0.0),
            end: const Offset(-0.03, 0.0),
          )..chain(CurveTween(curve: Curves.linear)),
          weight: 2.0,
        ),
        TweenSequenceItem<Offset>(
          tween: Tween<Offset>(
            begin: const Offset(-0.05, 0.0),
            end: Offset.zero,
          )..chain(CurveTween(curve: Curves.linear)),
          weight: 1.0,
        ),
      ],
    ).animate(CurvedAnimation(
      parent: _ctrlShake,
      curve: Curves.linear,
    ));

    _showHeaderTextForShortWhile();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _iconTimer?.cancel();
    disposeAll();
    super.dispose();
  }

  /// Clears the typed digits whenever the app is left: whoever opens it next may
  /// be someone else, and a PIN still filled in would be one slide from
  /// unlocking. Any state but resumed counts, since Android reports a paused
  /// app as inactive.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state != AppLifecycleState.resumed) _forgetDigits();
  }

  /// Clears the keypad too: it ignores taps while it still holds a full PIN.
  void _forgetDigits() {
    setState(() {
      _keypadCtrl.clear();
      _digitsEntered = 0;
      _pinEntered = null;
      _pinConfirmed = null;
    });
  }

  /// Brings the lock screen back when the app locked again during its fade out,
  /// ready for the PIN to be typed anew.
  void _stayLocked() {
    _forgetDigits();
    setState(() => _dismissing = false);
    bgStateKey.currentState?.animateToOpen();
  }

  _checkPin(String pin) async {
    log(Markers.userTap).trace("tappedCheckPin", (m) async {
      setState(() {
        _showHeaderIcon = true;
      });

      try {
        if (pin != _pinConfirmed) throw Exception("Pin mismatch");

        if (_isLocked.now) {
          if (_wrongAttempts >= 3) {
            throw Exception("Too many wrong attempts");
          }

          await _lock.canUnlock(m, pin);
          await _unlock(pin);
        } else {
          await _lock.setLock(m, pin);
          setState(() {
            _digitsEntered = 0;
            _pinEntered = null;
            _pinConfirmed = null;
          });
          _animateDismiss();
        }
      } catch (e) {
        _showHeaderTextForShortWhile();
        _ctrlShake.forward();

        Future.delayed(const Duration(milliseconds: 500), () {
          setState(() {
            _digitsEntered = 0;
            _pinEntered = null;
            _pinConfirmed = null;
            _keypadCtrl.clear();
          });
        });

        if (_isLocked.now) {
          _incrementWrongAttempts();
        }
      }
    });
  }

  // Fits four lines of the 28px status at default text size, the longest
  // translations wrap that far.
  static const double _headerHeight = 140;

  String _getHeaderString() {
    if (_wrongAttempts >= 3) {
      return "lock status too many attempts".i18n;
    } else if (_showHeaderIcon) {
      return "";
    } else if (_isLocked.now) {
      return "lock status locked".i18n;
    } else if (_pinEntered != null) {
      return "lock status enter to confirm".i18n;
    } else if (_hasPin.now) {
      return "lock status unlocked has pin".i18n;
    } else {
      return "lock status unlocked".i18n;
    }
  }

  Timer? _iconTimer;
  _showHeaderTextForShortWhile() {
    _iconTimer?.cancel();
    setState(() {
      _showHeaderIcon = false;
    });

    // Replace the header text with the lock icon after short while
    _iconTimer = Timer(const Duration(seconds: 5), () {
      setState(() {
        _showHeaderIcon = true;
      });
    });
  }

  _clear() async {
    log(Markers.userTap).trace("tappedClearLock", (m) async {
      _animateDismiss();
      await _lock.removeLock(m);
    });
  }

  _unlock(String pin) async {
    log(Markers.userTap).trace("tappedUnlock", (m) async {
      _animateDismiss();
      await _lock.unlock(m, pin);
    });
  }

  /// Runs at the end of the fade out. The fade may have begun before the app
  /// locked again, so it must not take the lock away then.
  _cancel() async {
    if (_isLocked.now) return _stayLocked();
    log(Markers.userTap).trace("tappedCancel", (m) async {
      await _stage.dismissModal(m);
    });
  }

  _animateDismiss() {
    _dismissing = true;
    bgStateKey.currentState?.animateToClose();
  }

  _handleCancelDelete() {
    if (_digitsEntered > 0) {
      _keypadCtrl.delete();
    } else {
      _animateDismiss();
    }
  }

  _handlePinConfirm() async {
    await sleepAsync(const Duration(milliseconds: 100));
    _keypadCtrl.clear();
    _showHeaderIcon = false;
  }

  Timer? _wrongAttemptsTimer;
  _incrementWrongAttempts() {
    _wrongAttemptsTimer?.cancel();
    setState(() {
      _wrongAttempts++;
    });

    if (_wrongAttempts >= 3) {
      _wrongAttemptsTimer = Timer(const Duration(seconds: 15), () {
        setState(() {
          _wrongAttempts = 0;
          _showHeaderIcon = false;
        });
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: BlurBackground(
        key: bgStateKey,
        canClose: () => !_isLocked.now,
        onClosed: _cancel,
        child: Container(
          constraints: const BoxConstraints(maxWidth: maxContentWidth),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const Spacer(),
              const SizedBox(height: 24),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 40),
                child: AnimatedCrossFade(
                  firstChild: SizedBox(
                    height: _headerHeight,
                    child: Center(
                      child: Icon(
                        _isLocked.now
                            ? CupertinoIcons.lock_fill
                            : CupertinoIcons.lock_open,
                        color: Colors.white,
                        size: 48,
                      ),
                    ),
                  ),
                  // Fixed height keeps the keypad in place; very large text or a
                  // long translation shrinks to fit instead of clipping.
                  secondChild: SizedBox(
                    height: _headerHeight,
                    child: LayoutBuilder(
                      builder: (context, constraints) => FittedBox(
                        fit: BoxFit.scaleDown,
                        child: SizedBox(
                          width: constraints.maxWidth,
                          child: Text(_getHeaderString(),
                              textAlign: TextAlign.center,
                              style: context.theme.text.hero.copyWith(
                                  color: Colors.white, fontWeight: FontWeight.normal)),
                        ),
                      ),
                    ),
                  ),
                  crossFadeState: _showHeaderIcon
                      ? CrossFadeState.showFirst
                      : CrossFadeState.showSecond,
                  duration: const Duration(milliseconds: 300),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(7.0),
                child: SlideTransition(
                  position: _animShake,
                  child: Circles(amount: 4, filled: _digitsEntered),
                ),
              ),
              const SizedBox(height: 32),
              SizedBox(
                width: 300,
                child: KeyPad(
                  pinLength: 4,
                  controller: _keypadCtrl,
                  onPinEntered: (pin) {
                    setState(() {
                      if (_pinEntered == null) {
                        _pinEntered = pin;
                        if (!_isLocked.now) _handlePinConfirm();
                      } else {
                        _pinConfirmed = pin;
                        _checkPin(_pinEntered ?? "");
                      }
                    });
                  },
                  onDigitEntered: (digits) => setState(() {
                    _digitsEntered = digits;
                    if (_pinConfirmed != null) {
                      _pinConfirmed = null;
                      _pinEntered = null;
                    }
                  }),
                ),
              ),
              const Spacer(),
              AnimatedCrossFade(
                crossFadeState: _pinEntered != null && _isLocked.now
                    ? CrossFadeState.showFirst
                    : CrossFadeState.showSecond,
                duration: const Duration(milliseconds: 300),
                firstChild: SizedBox(
                  height: 80,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 32.0),
                    child: SlideAction(
                      key: _slideUnlockKey,
                      onSubmit: () {
                        // Null when the app was left before the slider finished:
                        // nothing to check, and no wrong attempt either.
                        if (_pinEntered != null) {
                          setState(() {
                            _pinConfirmed = _pinEntered;
                          });
                          _checkPin(_pinEntered!);
                        }
                        Future.delayed(
                          const Duration(seconds: 1),
                          () => _slideUnlockKey.currentState?.reset(),
                        );
                      },
                      outerColor: Colors.white.withOpacity(0.2),
                      innerColor: Colors.black.withOpacity(0.4),
                      borderRadius: 12,
                      elevation: 0,
                      text: "lock action slide unlock".i18n,
                      textStyle: context.theme.text.headline.copyWith(
                          color: Colors.white, fontWeight: FontWeight.normal),
                      sliderButtonIcon: const Icon(CupertinoIcons.chevron_right,
                          color: Colors.white),
                      submittedIcon: const Icon(CupertinoIcons.chevron_right,
                          color: Colors.white),
                      sliderRotate: false,
                    ),
                  ),
                ),
                secondChild: SizedBox(
                  height: 80,
                  child: Opacity(
                    opacity: /*_isLocked ? 0.0 :*/ 1.0,
                    child: _dismissing
                        ? Container()
                        : Row(
                            children: [
                              if (_hasPin.now && !_isLocked.now)
                                GestureDetector(
                                  onTap: _clear,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 64),
                                    child: Text(
                                      "universal action clear".i18n,
                                      style: context.theme.text.headline.copyWith(
                                          color: Colors.white,
                                          fontWeight: FontWeight.normal),
                                    ),
                                  ),
                                ),
                              const Spacer(),
                              (_digitsEntered > 0)
                                  ? GestureDetector(
                                      onTap: _handleCancelDelete,
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 64),
                                        child: Text(
                                          // (_digitsEntered > 0)
                                          //     ? "universal action delete".i18n
                                          //     : "universal action cancel".i18n,
                                          "universal action delete".i18n,
                                          style: context.theme.text.headline.copyWith(
                                              color: Colors.white,
                                              fontWeight: FontWeight.normal),
                                        ),
                                      ),
                                    )
                                  : Container(),
                            ],
                          ),
                  ),
                ),
              ),
              const SizedBox(height: 60),
            ],
          ),
        ),
      ),
    );
  }
}
