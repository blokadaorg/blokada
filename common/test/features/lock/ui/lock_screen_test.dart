import 'dart:async';

import 'package:common/src/core/core.dart';
import 'package:common/src/features/lock/domain/lock.dart';
import 'package:common/src/features/lock/ui/circles.dart';
import 'package:common/src/features/lock/ui/lock_screen.dart';
import 'package:common/src/features/modal/ui/overlay.dart';
import 'package:common/src/platform/stage/channel.pg.dart';
import 'package:common/src/platform/stage/stage.dart';
import 'package:common/src/shared/ui/theme.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/annotations.dart';
import 'package:mockito/mockito.dart';
import 'package:slide_to_act_reborn/slide_to_act_reborn.dart';

import '../../../tools.dart';

@GenerateNiceMocks([MockSpec<StageOps>(), MockSpec<Scheduler>(), MockSpec<Persistence>()])
import 'lock_screen_test.mocks.dart';

const _pin = "1357";
const _wrongPin = "2468";

/// Drives the real lock screen, overlay, stage and lock actor. Only the native
/// side and the storage are fakes, since both holes these tests guard sat
/// between those parts and not inside one of them.
class _App {
  final WidgetTester tester;
  final Marker m;
  final stored = <String, String>{};

  /// How long the native side takes to confirm a closed modal.
  /// Null for a confirmation that never comes.
  Duration? dismissDelay = Duration.zero;

  final ops = MockStageOps();
  late StageStore stage;

  _App(this.tester, this.m);

  bool get isLocked => Core.get<IsLocked>().now;
  bool get showsLock => find.byType(LockScreen).evaluate().isNotEmpty;
  int get digits => tester.widget<Circles>(find.byType(Circles)).filled;

  /// The opacity the lock screen is heading to: 0 once it closes.
  double get opacity => tester
      .widget<AnimatedOpacity>(
        find.ancestor(of: find.byType(Circles), matching: find.byType(AnimatedOpacity)).first,
      )
      .opacity;

  Future<void> start(Flavor flavor, {String? pin}) async {
    tester.view.physicalSize = const Size(800, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    if (pin != null) stored["lock:pin"] = pin;

    Core.act = ActScreenplay(ActScenario.test, flavor, PlatformType.android);
    Core.register<Scheduler>(MockScheduler());

    final persistence = MockPersistence();
    when(persistence.load(any, any)).thenAnswer((i) async => stored[i.positionalArguments[1]]);
    when(persistence.save(any, any, any)).thenAnswer((i) async {
      stored[i.positionalArguments[1] as String] = i.positionalArguments[2] as String;
    });
    when(persistence.delete(any, any)).thenAnswer((i) async {
      stored.remove(i.positionalArguments[1]);
    });
    Core.register<Persistence>(persistence);

    when(ops.doShowModal(any)).thenAnswer((i) async {
      Timer(Duration.zero, () => stage.modalShown(i.positionalArguments[0] as StageModal, m));
    });
    when(ops.doDismissModal()).thenAnswer((_) async {
      final delay = dismissDelay;
      if (delay != null) Timer(delay, () => stage.modalDismissed(m));
    });
    Core.register<StageOps>(ops);
    stage = StageStore();
    Core.register<StageStore>(stage);

    Core.register(IsLocked());
    Core.register(HasPin());
    Core.register(ExistingPin());
    final lock = LockActor();
    Core.register(lock);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: const [_theme]),
        // The test font is far wider than the real one and would overflow.
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(0.5)),
          child: child!,
        ),
        home: const Scaffold(body: Stack(children: [Text("app content"), OverlaySheet()])),
      ),
    );
    unawaited(stage.setForeground(m));
    unawaited(lock.onStart(m));
    await settle();
  }

  /// Runs time in frame-sized steps: a real fade also ends on a frame of its own.
  Future<void> settle([Duration time = const Duration(seconds: 3)]) async {
    for (var t = Duration.zero; t < time; t += const Duration(milliseconds: 20)) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Future<void> type(String digits) async {
    for (final digit in digits.split("")) {
      await tester.tap(find.text(digit));
      await tester.pump(const Duration(milliseconds: 20));
    }
    await settle(const Duration(milliseconds: 400));
  }

  Future<void> dragSlider() async {
    // A slider used before slides back only once it shows again.
    await settle(const Duration(seconds: 2));
    if (!isLocked) return;
    await tester.drag(
      find.descendant(
        of: find.byType(SlideAction),
        matching: find.byIcon(CupertinoIcons.chevron_right),
      ),
      const Offset(400, 0),
    );
  }

  /// Slides to unlock and stops in the middle of the fade that follows.
  Future<void> slideUntilFading() async {
    await dragSlider();
    await _pumpUntil(() => !isLocked);
    await settle(const Duration(milliseconds: 100));
    expect(showsLock, true);
    expect(opacity, 0);
  }

  Future<void> _pumpUntil(bool Function() condition) async {
    for (var i = 0; i < 200 && !condition(); i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(condition(), true);
  }

  Future<void> unlock(String pin) async {
    await type(pin);
    await dragSlider();
    await settle();
  }

  /// Leaves like Android does: Flutter hears of it, then the stage does.
  Future<void> leave([Duration time = const Duration(seconds: 3)]) async {
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    unawaited(stage.setBackground(m));
    await settle(time);
  }

  /// Leaves like iOS does: inactive while the app still draws, the stage hears
  /// of it only once the app is in the background.
  Future<void> leaveOnIos() async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await settle(const Duration(milliseconds: 100));
    expect(showsLock, true);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    unawaited(stage.setBackground(m));
    await settle();
  }

  Future<void> comeBack() async {
    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    unawaited(stage.setForeground(m));
    await settle();
  }

  void expectLocked() {
    expect(isLocked, true);
    expect(stage.route.modal, StageModal.lock);
    expect(showsLock, true);
    expect(opacity, 1);
    expect(digits, 0);
  }

  void expectOpen() {
    expect(isLocked, false);
    expect(stage.route.modal, null);
    expect(showsLock, false);
  }
}

const _theme = BlokadaTheme(
  bgColor: Colors.black,
  bgColorHome1: Colors.black,
  bgColorHome2: Colors.black,
  bgColorHome3: Colors.black,
  bgColorCard: Colors.black,
  panelBackground: Colors.black,
  cloud: Colors.blue,
  accent: Colors.blue,
  freemium: Colors.orange,
  shadow: Colors.black,
  bgMiniCard: Colors.black,
  textPrimary: Colors.white,
  textSecondary: Colors.white70,
  divider: Colors.grey,
);

void main() {
  for (final flavor in Flavor.values) {
    group("${flavor.name} lock screen", () {
      void lockTest(String name, Future<void> Function(_App app) body) {
        testWidgets(name, (tester) async {
          await withTrace((m) => body(_App(tester, m)));
        });
      }

      lockTest("leaving clears a right PIN that was not slid", (app) async {
        await app.start(flavor, pin: _pin);
        await app.type(_pin);
        expect(app.digits, 4);

        await app.leave();
        await app.comeBack();
        app.expectLocked();

        // The slider may still be in the tree while hidden. It must not open.
        await app.tester.drag(find.byType(SlideAction), const Offset(400, 0), warnIfMissed: false);
        await app.settle();
        app.expectLocked();

        await app.unlock(_pin);
        app.expectOpen();
      });

      lockTest("leaving clears a partly typed PIN", (app) async {
        await app.start(flavor, pin: _pin);
        await app.type("13");
        expect(app.digits, 2);

        await app.leave();
        await app.comeBack();
        app.expectLocked();

        await app.unlock(_pin);
        app.expectOpen();
      });

      lockTest("leaving clears a first PIN that is not confirmed yet", (app) async {
        await app.start(flavor);
        unawaited(Core.get<LockActor>().autoLock(app.m));
        await app.settle();
        await app.type(_wrongPin);
        await app.type("24");
        expect(app.digits, 2);

        await app.leave();
        await app.comeBack();
        expect(app.showsLock, true);
        expect(app.digits, 0);

        // Starts over: the PIN typed before leaving is no longer awaiting its confirmation.
        await app.type(_pin);
        expect(app.stored, isEmpty);
        await app.type(_pin);
        await app.settle();
        expect(app.stored["lock:pin"], _pin);
        app.expectOpen();
      });

      // The slider animates for 900 ms before it submits.
      for (final ms in [200, 860]) {
        lockTest("leaving $ms ms after the slide keeps the app locked", (app) async {
          await app.start(flavor, pin: _pin);
          await app.type(_pin);
          await app.dragSlider();
          await app.settle(Duration(milliseconds: ms));
          expect(app.isLocked, true);

          await app.leave();
          await app.comeBack();
          app.expectLocked();

          await app.unlock(_pin);
          app.expectOpen();
        });
      }

      lockTest("leaving while the lock screen fades out keeps the app locked", (app) async {
        await app.start(flavor, pin: _pin);
        for (final away in [300, 3000, 300, 3000]) {
          await app.type(_pin);
          await app.slideUntilFading();
          await app.leave(Duration(milliseconds: away));
          await app.comeBack();
          app.expectLocked();
        }

        await app.unlock(_pin);
        app.expectOpen();
      });

      lockTest("leaving during the fade in the iOS event order keeps the app locked", (app) async {
        await app.start(flavor, pin: _pin);
        for (var i = 0; i < 2; i++) {
          await app.type(_pin);
          await app.slideUntilFading();
          await app.leaveOnIos();
          await app.comeBack();
          app.expectLocked();
        }

        await app.unlock(_pin);
        app.expectOpen();
      });

      lockTest("a missing dismiss confirmation keeps the lock, and the PIN opens it", (app) async {
        await app.start(flavor, pin: _pin);
        await app.type(_pin);
        app.dismissDelay = null;
        await app.slideUntilFading();
        await app.settle(const Duration(milliseconds: 500));

        await app.leave();
        await app.comeBack();
        expect(app.stage.route.isForeground(), true);
        app.expectLocked();

        // It comes after all, too late to count.
        unawaited(app.stage.modalDismissed(app.m));
        await app.settle();
        app.expectLocked();

        app.dismissDelay = Duration.zero;
        await app.unlock(_pin);
        app.expectOpen();
      });

      lockTest("leaving while the stage closes the lock keeps the app locked", (app) async {
        await app.start(flavor, pin: _pin);
        await app.type(_pin);
        app.dismissDelay = const Duration(milliseconds: 300);
        await app.slideUntilFading();
        // The fade is over, the native side has not confirmed yet.
        await app.settle(const Duration(milliseconds: 360));
        verify(app.ops.doDismissModal()).called(1);
        expect(app.stage.route.modal, StageModal.lock);

        await app.leave(const Duration(milliseconds: 40));
        expect(app.stage.route.modal, StageModal.lock);
        expect(app.isLocked, true);
        await app.settle(const Duration(milliseconds: 260));
        await app.comeBack();
        app.expectLocked();

        await app.unlock(_pin);
        app.expectOpen();
      });

      lockTest("leaving right after setting a first PIN locks the app", (app) async {
        await app.start(flavor);
        unawaited(Core.get<LockActor>().autoLock(app.m));
        await app.settle();
        await app.type(_pin);
        for (final digit in _pin.split("")) {
          await app.tester.tap(find.text(digit));
          await app.tester.pump(const Duration(milliseconds: 20));
        }
        await app.settle(const Duration(milliseconds: 100));
        expect(app.stored["lock:pin"], _pin);
        expect(app.showsLock, true);
        expect(app.opacity, 0);

        await app.leave();
        await app.comeBack();
        app.expectLocked();

        await app.unlock(_pin);
        app.expectOpen();
      });

      lockTest("a wrong PIN stays locked, the right one opens after it", (app) async {
        await app.start(flavor, pin: _pin);
        app.expectLocked();
        await app.unlock(_wrongPin);
        app.expectLocked();
        await app.unlock(_pin);
        app.expectOpen();

        // Leaving an open app locks it, as before.
        await app.leave();
        await app.comeBack();
        app.expectLocked();
        await app.unlock(_pin);
        app.expectOpen();
      });
    });
  }
}
