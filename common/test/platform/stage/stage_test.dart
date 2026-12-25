import 'dart:async';

import 'package:common/src/core/core.dart';
import 'package:common/src/platform/stage/channel.pg.dart';
import 'package:common/src/platform/stage/stage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/annotations.dart';
import 'package:mockito/mockito.dart';

import '../../tools.dart';
@GenerateNiceMocks([
  MockSpec<StageOps>(),
  MockSpec<Scheduler>(),
])
import 'stage_test.mocks.dart';

void main() {
  group("store", () {
    test("setBackground", () async {
      await withTrace((m) async {
        final ops = MockStageOps();
        Core.register<StageOps>(ops);
        Core.register<Scheduler>(MockScheduler());

        final subject = StageStore();
        await subject.setReady(true, m);
        expect(subject.route.isForeground(), false);

        await subject.setForeground(m);

        await subject.setRoute("home", m);
        expect(subject.route.isForeground(), true);

        await subject.setBackground(m);
        expect(subject.route.isForeground(), false);
      });
    });

    test("setRoute", () async {
      await withTrace((m) async {
        final ops = MockStageOps();
        Core.register<StageOps>(ops);
        Core.register<Scheduler>(MockScheduler());

        final subject = StageStore();
        await subject.setReady(true, m);
        await subject.setForeground(m);

        await subject.setRoute("activity", m);
        expect(subject.route.isBecameTab(StageTab.activity), true);

        await subject.setRoute("settings", m);
        expect(subject.route.isBecameTab(StageTab.settings), true);

        await subject.setRoute("settings/test", m);
        expect(subject.route.isTab(StageTab.settings), true);
        expect(subject.route.route.payload, "test");
      });
    });

    test("showModal", () async {
      await withTrace((m) async {
        final ops = MockStageOps();
        Core.register<StageOps>(ops);
        Core.register<Scheduler>(MockScheduler());

        final subject = StageStore();
        await subject.setReady(true, m);
        await subject.setForeground(m);
        expect(subject.route.modal, null);

        _simulateConfirmation(() async {
          await subject.modalShown(StageModal.plusLocationSelect, m);
        });

        await subject.showModal(StageModal.plusLocationSelect, m);
        expect(subject.route.modal, StageModal.plusLocationSelect);

        _simulateConfirmation(() async {
          await subject.modalDismissed(m);
        });

        await subject.dismissModal(m);
        expect(subject.route.modal, null);
      });
    });

    // test("backgroundAndModal", () async {
    //   await withTrace((m) async {
    //     final ops = MockStageOps();
    //     DI.register<StageOps>(ops);
    //     DI.register<Scheduler>(MockScheduler());
    //
    //     final subject = StageStore();
    //     subject.act = mockedAct;
    //     await subject.setReady(true, m);
    //     expect(subject.route.isForeground(), false);
    //     expect(subject.route.modal, null);
    //
    //     await subject.setForeground(m);
    //
    //     await subject.setRoute("home", m);
    //     expect(subject.route.isForeground(), true);
    //
    //     _simulateConfirmation(() async {
    //       await subject.modalShown(StageModal.payment, m);
    //     });
    //
    //     await subject.showModal(StageModal.payment, m);
    //     expect(subject.route.modal, StageModal.payment);
    //
    //     await subject.setBackground(m);
    //     await subject.setBackground(m); // double event on purpose
    //     expect(subject.route.isForeground(), false);
    //
    //     await subject.setForeground(m);
    //     await subject.setForeground(m);
    //     expect(subject.route.modal, StageModal.payment);
    //   });
    // });

    test("advancedModalManagement", () async {
      await withTrace((m) async {
        final ops = MockStageOps();
        Core.register<StageOps>(ops);
        Core.register<Scheduler>(MockScheduler());

        final subject = StageStore();
        await subject.setReady(true, m);
        await subject.setForeground(m);
        expect(subject.route.modal, null);

        // _simulateConfirmation(() async {
        //   await subject.modalShown(StageModal.help);
        // });
        //
        // await subject.showModal(StageModal.help);
        // expect(subject.route.modal, StageModal.help);

        // User having one sheet opened and opening another one
        _simulateConfirmation(() async {
          await subject.modalDismissed(m);
          await sleepAsync(const Duration(milliseconds: 600));
          _simulateConfirmation(() async {
            await subject.modalShown(StageModal.plusLocationSelect, m);
          });
        });
        await subject.showModal(StageModal.plusLocationSelect, m);
        expect(subject.route.modal, StageModal.plusLocationSelect);

        // Same but manual dismiss
        _simulateConfirmation(() async {
          await subject.modalDismissed(m);
        });
        await subject.dismissModal(m);
        _simulateConfirmation(() async {
          await subject.modalShown(StageModal.help, m);
        });
        await subject.showModal(StageModal.help, m);

        expect(subject.route.modal, StageModal.help);
      });
    });

    test("delayedEvents", () async {
      await withTrace((m) async {
        final ops = MockStageOps();
        Core.register<StageOps>(ops);
        Core.register<Scheduler>(MockScheduler());

        final subject = StageStore();

        // Stage is not ready, should save this route for later
        await subject.setRoute("activity", m);
        expect(subject.route.isBecameTab(StageTab.activity), false);

        await subject.setReady(true, m);
        await subject.setForeground(m);

        expect(subject.route.isBecameTab(StageTab.activity), true);

        // When going bg, events wait until foreground
        await subject.setBackground(m);
        expect(subject.route.modal, null);

        // This one gets saved
        await subject.showModal(StageModal.plusLocationSelect, m);
        expect(subject.route.modal, null);

        _simulateConfirmation(() async {
          await subject.modalShown(StageModal.plusLocationSelect, m);
        });

        // Now modal will be shown
        await subject.setForeground(m);
        expect(subject.route.modal, StageModal.plusLocationSelect);
      });
    });

    test("routeChanged", () async {
      await withTrace((m) async {
        final ops = MockStageOps();
        Core.register<StageOps>(ops);
        Core.register<Scheduler>(MockScheduler());

        final subject = StageStore();

        int counter = 0;
        subject.addOnValue(routeChanged, (route, m) {
          expect(route.isForeground(), counter++ != 1);
        });

        await subject.setReady(true, m);
        await subject.setBackground(m);
        await subject.setForeground(m);
      });
    });
  });

  group("dismissing a modal", () {
    // Shows [modal] on a stage in the foreground, with the native side
    // confirming what is shown and leaving dismissals to each test.
    Future<(StageStore, MockStageOps)> stageShowing(StageModal modal, Marker m) async {
      final ops = MockStageOps();
      Core.register<StageOps>(ops);
      Core.register<Scheduler>(MockScheduler());

      final subject = StageStore();
      when(ops.doShowModal(any)).thenAnswer((i) async {
        _simulateConfirmation(() => subject.modalShown(i.positionalArguments[0] as StageModal, m));
      });
      await subject.setForeground(m);
      await subject.showModal(modal, m);
      expect(subject.route.modal, modal);
      return (subject, ops);
    }

    // Leaves and returns the way auto-lock does it, showing the lock on leave.
    Future<void> leaveAndReturn(StageStore subject, Marker m) async {
      subject.addOn(willEnterBackground, (m) => subject.showModal(StageModal.lock, m));
      const limit = Duration(seconds: 5);
      await subject.setBackground(m).timeout(limit);
      expect(subject.route.isForeground(), false);
      expect(subject.route.modal, StageModal.lock);
      await subject.setForeground(m).timeout(limit);
      expect(subject.route.isForeground(), true);
      expect(subject.route.modal, StageModal.lock);
    }

    test("a lock dismissal that is never confirmed blocks nothing", () async {
      await withTrace((m) async {
        final (subject, ops) = await stageShowing(StageModal.lock, m);
        final dismissal = subject.dismissModal(m);

        await leaveAndReturn(subject, m);
        await dismissal;

        // The late confirmation is ignored, the next dismissal works.
        await subject.modalDismissed(m);
        expect(subject.route.modal, StageModal.lock);

        when(ops.doDismissModal()).thenAnswer((_) async {
          _simulateConfirmation(() => subject.modalDismissed(m));
        });
        await subject.dismissModal(m);
        expect(subject.route.modal, null);
      });
    });

    test("a lock dismissal that throws blocks nothing", () async {
      await withTrace((m) async {
        final (subject, ops) = await stageShowing(StageModal.lock, m);
        when(ops.doDismissModal()).thenAnswer((_) async {
          await sleepAsync(const Duration(milliseconds: 20));
          throw Exception("native failed");
        });
        final dismissal = expectLater(subject.dismissModal(m), throwsException);

        await leaveAndReturn(subject, m);
        await dismissal;

        when(ops.doDismissModal()).thenAnswer((_) async {
          _simulateConfirmation(() => subject.modalDismissed(m));
        });
        await subject.dismissModal(m);
        expect(subject.route.modal, null);
      });
    });

    // Passes without the lock's special handling too: other modals must not
    // notice it.
    test("another modal is not waited for and closes on a late confirmation", () async {
      await withTrace((m) async {
        const modal = StageModal.plusLocationSelect;
        final (subject, ops) = await stageShowing(modal, m);
        final dismissal = subject.dismissModal(m);

        // Asking for the modal that is closing returns at once and shows nothing.
        await subject.showModal(modal, m).timeout(const Duration(milliseconds: 500));
        verify(ops.doShowModal(modal)).called(1);

        await sleepAsync(const Duration(milliseconds: 1200));
        expect(subject.route.modal, modal);
        await subject.modalDismissed(m);
        await dismissal;
        expect(subject.route.modal, null);

        await subject.showModal(modal, m);
        expect(subject.route.modal, modal);
        verify(ops.doShowModal(modal)).called(1);

        // Closed by the user on the native side, with no dismissal pending.
        await subject.modalDismissed(m);
        expect(subject.route.modal, null);
      });
    });
  });

  group("stageRouteState", () {
    test("basicTest", () async {
      await withTrace((m) async {
        // Init state (background)
        StageRouteState route = StageRouteState.init();

        expect(route.isForeground(), false);
        expect(route.isBecameForeground(), false);
        expect(route.isTab(StageTab.home), false);
        expect(route.isBecameTab(StageTab.home), false);
        expect(route.isMainRoute(), true);

        // Opened home tab (foreground)
        route = route.newTab(StageTab.home);

        expect(route.isForeground(), true);
        expect(route.isBecameForeground(), true);
        expect(route.isTab(StageTab.home), true);
        expect(route.isBecameTab(StageTab.home), true);
        expect(route.isMainRoute(), true);

        // Opened a sheet, same tab
        route = route.newModal(StageModal.plusLocationSelect);

        expect(route.isForeground(), true);
        expect(route.isBecameForeground(), false);
        expect(route.isBecameTab(StageTab.home), false);
        expect(route.isTab(StageTab.home), true);
        expect(route.isMainRoute(), false);
        expect(route.isModal(StageModal.plusLocationSelect), true);

        // Dismissed the sheet, same tab, should not report this tab again
        route = route.newModal(null);

        expect(route.isBecameForeground(), false);
        expect(route.isBecameTab(StageTab.home), false);
        expect(route.isTab(StageTab.home), true);
        expect(route.isMainRoute(), true);
        expect(route.isModal(StageModal.plusLocationSelect), false);

        // Another tab
        route = route.newTab(StageTab.settings);

        expect(route.isBecameForeground(), false);
        expect(route.isBecameTab(StageTab.settings), true);
        expect(route.isMainRoute(), true);

        // Deep navigation within tab
        route = route.newRoute(StageRoute.fromPath("settings/account"));

        expect(route.isBecameForeground(), false);
        expect(route.isBecameTab(StageTab.settings), false);
        expect(route.isTab(StageTab.settings), true);
        expect(route.isMainRoute(), false);
        expect(route.route.payload, "account");

        // Background
        route = route.newBg();

        expect(route.isForeground(), false);
        expect(route.isBecameForeground(), false);

        // Came back to deep navigation, should report this tab again
        route = route.newRoute(StageRoute.fromPath("settings/account"));

        expect(route.isBecameForeground(), true);
        expect(route.isBecameTab(StageTab.settings), true);
        expect(route.isMainRoute(), false);

        // Navigate home, open a sheet, and then go bg
        route = route.newTab(StageTab.home);
        route = route.newModal(StageModal.plusLocationSelect);
        route = route.newBg();

        expect(route.isForeground(), false);
        expect(route.isBecameForeground(), false);
        expect(route.isModal(StageModal.plusLocationSelect), true);
        expect(route.isBecameModal(StageModal.plusLocationSelect), false);
        expect(route.isMainRoute(), false);

        // Coming back to foreground
        route = route.newTab(StageTab.home);

        expect(route.isForeground(), true);
        expect(route.isBecameForeground(), true);
        expect(route.isModal(StageModal.plusLocationSelect), true);
        expect(route.isBecameModal(StageModal.plusLocationSelect), false);
        expect(route.isMainRoute(), false);

        // Open another sheet
        route = route.newModal(StageModal.help);
        expect(route.isModal(StageModal.help), true);
        expect(route.isBecameModal(StageModal.help), true);

        // Modal, Bg, hack fg, see if modal preserved
        route = route.newBg();
        route = StageRouteState.init().newFg(m: StageModal.help);
        expect(route.isForeground(), true);
        expect(route.isBecameForeground(), true);
        expect(route.isModal(StageModal.help), true);
      });
    });
  });
}

_simulateConfirmation(Function callback) {
  // Simulate the confirmation coming after a while
  Timer(const Duration(milliseconds: 1), () async {
    await callback();
  });
}
