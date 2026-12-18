import 'dart:async';

import 'package:common/src/features/modal/domain/modal.dart';
import 'package:common/src/features/payment/domain/payment.dart';
import 'package:common/src/features/safari/domain/safari.dart';
import 'package:common/src/core/core.dart';
import 'package:common/src/platform/account/account.dart';
import 'package:common/src/platform/account/api.dart';
import 'package:common/src/platform/account/refresh/refresh.dart';
import 'package:common/src/platform/app/app.dart';
import 'package:common/src/platform/app/channel.pg.dart';
import 'package:common/src/platform/app/start/start.dart';
import 'package:common/src/platform/device/device.dart';
import 'package:common/src/platform/perm/perm.dart';
import 'package:common/src/platform/stage/channel.pg.dart';
import 'package:common/src/platform/stage/stage.dart';
import 'package:common/src/features/plus/domain/vpn/vpn.dart';
import 'package:common/src/features/plus/domain/plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/annotations.dart';
import 'package:mockito/mockito.dart';

import '../../../tools.dart';
@GenerateNiceMocks([
  MockSpec<AppStore>(),
  MockSpec<Scheduler>(),
  MockSpec<AppStartStore>(),
  MockSpec<DeviceStore>(),
  MockSpec<PlatformPermActor>(),
  MockSpec<AccountStore>(),
  MockSpec<StageStore>(),
  MockSpec<AccountRefreshStore>(),
  MockSpec<VpnActor>(),
  MockSpec<PlusActor>(),
  MockSpec<PaymentActor>(),
  MockSpec<BlockawebPingValue>(),
])
import 'start_test.mocks.dart';

void main() {
  group("store", () {
    test("pauseAppUntil", () async {
      await withTrace((m) async {
        final app = MockAppStore();
        final conditions = AppStatusStrategy(accountIsFreemium: false);
        when(app.conditions).thenReturn(conditions);
        Core.register<AppStore>(app);

        Core.register<PlusActor>(MockPlusActor());

        final device = MockDeviceStore();
        Core.register<DeviceStore>(device);

        final timer = MockScheduler();
        Core.register<Scheduler>(timer);

        final ping = MockBlockawebPingValue();
        when(ping.isPingValidAndActive(any)).thenReturn(false);
        Core.register<BlockawebPingValue>(ping);

        final subject = AppStartStore();
        final duration = const Duration(seconds: 30);

        await subject.pauseAppUntil(duration, m);

        verify(app.appPaused(true, m)).called(1);
        verify(
          device.setCloudEnabled(m, false, pauseDuration: duration),
        ).called(1);
      });
    });

    test("pauseAppIndefinitely", () async {
      await withTrace((m) async {
        final app = MockAppStore();
        final conditions = AppStatusStrategy(accountIsFreemium: false);
        when(app.conditions).thenReturn(conditions);
        Core.register<AppStore>(app);

        Core.register<PlusActor>(MockPlusActor());

        final device = MockDeviceStore();
        Core.register<DeviceStore>(device);

        final timer = MockScheduler();
        Core.register<Scheduler>(timer);

        final ping = MockBlockawebPingValue();
        when(ping.isPingValidAndActive(any)).thenReturn(false);
        Core.register<BlockawebPingValue>(ping);

        final subject = AppStartStore();

        await subject.pauseAppIndefinitely(m);

        verify(app.appPaused(true, m)).called(1);
        verify(device.setCloudEnabled(m, false, pauseDuration: null)).called(1);
      });
    });

    test("unpauseApp", () async {
      await withTrace((m) async {
        final app = MockAppStore();
        final conditions = AppStatusStrategy(accountIsFreemium: false);
        when(app.conditions).thenReturn(conditions);
        Core.register<AppStore>(app);

        Core.register<PlusActor>(MockPlusActor());

        final device = MockDeviceStore();
        Core.register<DeviceStore>(device);

        final perm = MockPlatformPermActor();
        when(perm.isPrivateDnsEnabledFor(any)).thenAnswer((_) => false);
        Core.register<PlatformPermActor>(perm);

        final account = MockAccountStore();
        when(account.type).thenAnswer((_) => AccountType.cloud);
        Core.register<AccountStore>(account);

        final timer = MockScheduler();
        Core.register<Scheduler>(timer);

        final stage = MockStageStore();
        Core.register<StageStore>(stage);

        final ping = MockBlockawebPingValue();
        when(ping.isPingValidAndActive(any)).thenReturn(false);
        Core.register<BlockawebPingValue>(ping);

        final subject = AppStartStore();

        // No perms
        await expectLater(subject.unpauseApp(m), throwsException);
        verifyNever(device.setCloudEnabled(any, any));

        when(perm.isPrivateDnsEnabledFor(any)).thenAnswer((_) => true);
        await subject.unpauseApp(m);

        verify(app.appPaused(false, m)).called(1);
        verify(device.setCloudEnabled(m, true)).called(1);
      });
    });

    test("onAppStatusSkipsPlusLocationForNonPlusAccount", () async {
      await withTrace((m) async {
        final app = MockAppStore();
        final conditions = AppStatusStrategy(
          accountIsCloud: true,
          accountIsPlus: false,
          plusPermEnabled: true,
        );
        when(app.conditions).thenReturn(conditions);
        when(app.status).thenReturn(AppStatus.deactivated);
        Core.register<AppStore>(app);

        Core.register<PlusActor>(MockPlusActor());

        final account = MockAccountStore();
        when(account.type).thenReturn(AccountType.cloud);
        Core.register<AccountStore>(account);

        final stage = MockStageStore();
        Core.register<StageStore>(stage);

        final timer = MockScheduler();
        Core.register<Scheduler>(timer);

        final ping = MockBlockawebPingValue();
        when(ping.isPingValidAndActive(any)).thenReturn(false);
        Core.register<BlockawebPingValue>(ping);

        final subject = AppStartStore();
        await subject.onAppStatus(m);

        verifyNever(stage.showModal(StageModal.plusLocationSelect, any));
      });
    });

    test("onAppStatusShowsDnsOnboardingWhenForegroundCheckSettlesWithoutPerms", () async {
      await withTrace((m) async {
        final modal = CurrentModalValue();
        Core.register(modal);

        final app = MockAppStore();
        var conditions = AppStatusStrategy(
          accountIsCloud: true,
          cloudPermEnabled: false,
          cloudPermCheckSettled: false,
        );
        when(app.conditions).thenAnswer((_) => conditions);
        when(app.status).thenReturn(AppStatus.deactivated);
        Core.register<AppStore>(app);

        Core.register<PlusActor>(MockPlusActor());

        final account = MockAccountStore();
        when(account.type).thenReturn(AccountType.cloud);
        Core.register<AccountStore>(account);

        final device = MockDeviceStore();
        when(device.cloudEnabled).thenReturn(true);
        Core.register<DeviceStore>(device);

        final stage = MockStageStore();
        when(stage.route).thenReturn(StageRouteState.init().newFg());
        Core.register<StageStore>(stage);

        Core.register<Scheduler>(MockScheduler());

        final ping = MockBlockawebPingValue();
        when(ping.isPingValidAndActive(any)).thenReturn(false);
        Core.register<BlockawebPingValue>(ping);

        final subject = AppStartStore();
        await subject.onAppStatus(m);

        conditions = conditions.update(cloudPermCheckSettled: true);
        await subject.onAppStatus(m);

        expect(modal.present, Modal.onboardPrivateDns);
      });
    });

    test("onAppStatusDismissesDnsOnboardingWhenCloudPermFlipsTrue", () async {
      await withTrace((m) async {
        final modal = CurrentModalValue();
        Core.register(modal);

        final app = MockAppStore();
        var conditions = AppStatusStrategy(
          accountIsCloud: true,
          cloudPermEnabled: false,
          cloudPermCheckSettled: true,
        );
        when(app.conditions).thenAnswer((_) => conditions);
        when(app.status).thenReturn(AppStatus.deactivated);
        Core.register<AppStore>(app);

        Core.register<PlusActor>(MockPlusActor());

        final account = MockAccountStore();
        when(account.type).thenReturn(AccountType.cloud);
        Core.register<AccountStore>(account);

        final device = MockDeviceStore();
        when(device.cloudEnabled).thenReturn(true);
        Core.register<DeviceStore>(device);

        final stage = MockStageStore();
        when(stage.route).thenReturn(StageRouteState.init().newFg());
        Core.register<StageStore>(stage);

        Core.register<Scheduler>(MockScheduler());

        final ping = MockBlockawebPingValue();
        when(ping.isPingValidAndActive(any)).thenReturn(false);
        Core.register<BlockawebPingValue>(ping);

        final subject = AppStartStore();

        // Pre-condition: the DNS wizard is currently shown.
        await modal.change(m, Modal.onboardPrivateDns);
        expect(modal.present, Modal.onboardPrivateDns);

        // The user fixes DNS in system settings → cloudPermEnabled flips
        // true → onAppStatus fires → BottomManagerSheet listens for null
        // and pops the active sheet.
        conditions = conditions.update(cloudPermEnabled: true);
        await subject.onAppStatus(m);

        expect(modal.present, null);
      });
    });

    test("onAppStatusLeavesAndroidDnsSheetToVerify", () async {
      await withTrace((m) async {
        Core.act = ActScreenplay(ActScenario.test, Flavor.v6, PlatformType.android);
        final modal = CurrentModalValue();
        Core.register(modal);

        final app = MockAppStore();
        var conditions = AppStatusStrategy(
          accountIsCloud: true,
          cloudPermEnabled: false,
          cloudPermCheckSettled: true,
        );
        when(app.conditions).thenAnswer((_) => conditions);
        when(app.status).thenReturn(AppStatus.deactivated);
        Core.register<AppStore>(app);

        Core.register<PlusActor>(MockPlusActor());

        final account = MockAccountStore();
        when(account.type).thenReturn(AccountType.cloud);
        Core.register<AccountStore>(account);

        final device = MockDeviceStore();
        when(device.cloudEnabled).thenReturn(true);
        Core.register<DeviceStore>(device);

        final stage = MockStageStore();
        when(stage.route).thenReturn(StageRouteState.init().newFg());
        Core.register<StageStore>(stage);

        Core.register<Scheduler>(MockScheduler());

        final ping = MockBlockawebPingValue();
        when(ping.isPingValidAndActive(any)).thenReturn(false);
        Core.register<BlockawebPingValue>(ping);

        final subject = AppStartStore();

        // Pre-condition: the DNS wizard is currently shown.
        await modal.change(m, Modal.onboardPrivateDns);
        expect(modal.present, Modal.onboardPrivateDns);

        // On Android the sheet stays: it checks that DNS really goes
        // through Blokada, then closes itself or shows help.
        conditions = conditions.update(cloudPermEnabled: true);
        await subject.onAppStatus(m);

        expect(modal.present, Modal.onboardPrivateDns);
      });
    });

    test("onAppStatusDoesNotShowDnsOnboardingForBackgroundRoute", () async {
      await withTrace((m) async {
        final modal = CurrentModalValue();
        Core.register(modal);

        final app = MockAppStore();
        final conditions = AppStatusStrategy(
          accountIsCloud: true,
          cloudPermEnabled: false,
          cloudPermCheckSettled: true,
        );
        when(app.conditions).thenReturn(conditions);
        when(app.status).thenReturn(AppStatus.deactivated);
        Core.register<AppStore>(app);

        Core.register<PlusActor>(MockPlusActor());

        final account = MockAccountStore();
        when(account.type).thenReturn(AccountType.cloud);
        Core.register<AccountStore>(account);

        final device = MockDeviceStore();
        when(device.cloudEnabled).thenReturn(true);
        Core.register<DeviceStore>(device);

        final stage = MockStageStore();
        when(stage.route).thenReturn(StageRouteState.init());
        Core.register<StageStore>(stage);

        Core.register<Scheduler>(MockScheduler());

        final ping = MockBlockawebPingValue();
        when(ping.isPingValidAndActive(any)).thenReturn(false);
        Core.register<BlockawebPingValue>(ping);

        final subject = AppStartStore();
        await subject.onAppStatus(m);

        expect(modal.present, null);
      });
    });

    // // Can toggle
    // await subject.toggleApp;
    // expect(subject.status, AppStatus.paused);
    // await subject.toggleApp;
    // expect(subject.status, AppStatus.activatedCloud);
    //
    // // Same for toggling
    // await subject.toggleApp;
    // expect(subject.status, AppStatus.deactivated);
  });

  group("storeErrors", () {
    test("onUnpauseAppWillShowPaymentModalOnInactiveAccount", () async {
      await withTrace((m) async {
        Core.register<Scheduler>(MockScheduler());

        final stage = MockStageStore();
        Core.register<StageStore>(stage);

        final account = MockAccountStore();
        when(account.type).thenAnswer((_) => AccountType.libre);
        when(account.isFreemium).thenAnswer((_) => false); // Not freemium
        Core.register<AccountStore>(account);

        final app = MockAppStore();
        final conditions = AppStatusStrategy(accountIsFreemium: false);
        when(app.conditions).thenReturn(conditions);
        Core.register<AppStore>(app);

        final perm = MockPlatformPermActor();
        when(perm.isPrivateDnsEnabledFor(any)).thenAnswer((_) => false);
        Core.register<PlatformPermActor>(perm);

        final payment = MockPaymentActor();
        Core.register<PaymentActor>(payment);

        final ping = MockBlockawebPingValue();
        when(ping.isPingValidAndActive(any)).thenReturn(false);
        Core.register<BlockawebPingValue>(ping);

        final subject = AppStartStore();

        await subject.unpauseApp(m);

        verify(payment.openPaymentScreen((any))).called(1);
      });
    });

    test("onUnpauseAppWillShowOnboardingOnMissingPerms", () async {
      await withTrace((m) async {
        Core.register<Scheduler>(MockScheduler());

        final stage = MockStageStore();
        Core.register<StageStore>(stage);

        final account = MockAccountStore();
        when(account.type).thenAnswer((_) => AccountType.cloud);
        Core.register<AccountStore>(account);

        final device = DeviceStore();
        Core.register<DeviceStore>(device);

        final perm = MockPlatformPermActor();
        when(perm.isPrivateDnsEnabledFor(any)).thenAnswer((_) => false);
        Core.register<PlatformPermActor>(perm);

        final app = MockAppStore();
        final conditions = AppStatusStrategy(accountIsFreemium: false);
        when(app.conditions).thenReturn(conditions);
        Core.register<AppStore>(app);

        final ping = MockBlockawebPingValue();
        when(ping.isPingValidAndActive(any)).thenReturn(false);
        Core.register<BlockawebPingValue>(ping);

        final subject = AppStartStore();

        await expectLater(subject.unpauseApp(m), throwsException);
      });
    });

    test(
      "onUnpauseAppFreemiumWithActiveSafariExtensionShouldActivate",
      () async {
        await withTrace((m) async {
          Core.register<Scheduler>(MockScheduler());

          final stage = MockStageStore();
          Core.register<StageStore>(stage);

          final account = MockAccountStore();
          when(account.type).thenAnswer((_) => AccountType.libre);
          when(account.isFreemium).thenAnswer((_) => true);
          Core.register<AccountStore>(account);

          final device = MockDeviceStore();
          Core.register<DeviceStore>(device);

          final perm = MockPlatformPermActor();
          Core.register<PlatformPermActor>(perm);

          final app = MockAppStore();
          final conditions = AppStatusStrategy(accountIsFreemium: true);
          when(app.conditions).thenReturn(conditions);
          Core.register<AppStore>(app);

          Core.register<PlusActor>(MockPlusActor());

          final ping = MockBlockawebPingValue();
          final activePing = JsonBlockaweb(
            timestamp: DateTime.now().subtract(const Duration(minutes: 30)),
            active: true,
            freemium: true,
          );
          when(
            ping.fetch(any, force: true),
          ).thenAnswer((_) async => activePing);
          when(ping.isPingValidAndActive(activePing)).thenReturn(true);
          Core.register<BlockawebPingValue>(ping);

          final subject = AppStartStore();

          await subject.unpauseApp(m);

          // Should activate successfully without throwing exception
          verify(app.appPaused(false, m)).called(1);
          verifyNever(device.setCloudEnabled(m, true));
        });
      },
    );

    test(
      "onUnpauseAppFreemiumWithInactiveSafariExtensionShouldShowPaywall",
      () async {
        await withTrace((m) async {
          final modal = CurrentModalValue();
          Core.register(modal);
          Core.register<Scheduler>(MockScheduler());

          final stage = MockStageStore();
          Core.register<StageStore>(stage);

          final account = MockAccountStore();
          when(account.type).thenAnswer((_) => AccountType.libre);
          when(account.isFreemium).thenAnswer((_) => true);
          Core.register<AccountStore>(account);

          final app = MockAppStore();
          final conditions = AppStatusStrategy(accountIsFreemium: true);
          when(app.conditions).thenReturn(conditions);
          Core.register<AppStore>(app);

          Core.register<PlusActor>(MockPlusActor());

          final perm = MockPlatformPermActor();
          Core.register<PlatformPermActor>(perm);

          final payment = MockPaymentActor();
          Core.register<PaymentActor>(payment);

          final ping = MockBlockawebPingValue();
          final inactivePing = JsonBlockaweb(
            timestamp: DateTime.now().subtract(const Duration(days: 2)),
            active: false,
            freemium: true,
          );
          when(
            ping.fetch(any, force: true),
          ).thenAnswer((_) async => inactivePing);
          when(ping.isPingValidAndActive(inactivePing)).thenReturn(false);
          Core.register<BlockawebPingValue>(ping);

          final subject = AppStartStore();

          await subject.unpauseApp(m);

          // Should show paywall
          verify(payment.openPaymentScreen(any)).called(1);
          expect(modal.present, null);
        });
      },
    );

    test(
      "onUnpauseAppFreemiumWithNoSafariExtensionPingShouldShowPaywall",
      () async {
        await withTrace((m) async {
          Core.register<Scheduler>(MockScheduler());

          final stage = MockStageStore();
          Core.register<StageStore>(stage);

          final account = MockAccountStore();
          when(account.type).thenAnswer((_) => AccountType.libre);
          when(account.isFreemium).thenAnswer((_) => true);
          Core.register<AccountStore>(account);

          final app = MockAppStore();
          final conditions = AppStatusStrategy(accountIsFreemium: true);
          when(app.conditions).thenReturn(conditions);
          Core.register<AppStore>(app);

          Core.register<PlusActor>(MockPlusActor());

          final perm = MockPlatformPermActor();
          Core.register<PlatformPermActor>(perm);

          final payment = MockPaymentActor();
          Core.register<PaymentActor>(payment);

          final ping = MockBlockawebPingValue();
          when(ping.fetch(any, force: true)).thenAnswer((_) async => null);
          when(ping.isPingValidAndActive(null)).thenReturn(false);
          Core.register<BlockawebPingValue>(ping);

          final subject = AppStartStore();

          await subject.unpauseApp(m);

          // Should show paywall
          verify(payment.openPaymentScreen(any)).called(1);
        });
      },
    );

    test(
      "onUnpauseAppFreemiumWithBeforePaywallOrderShowsEssentialsOnboardingFirst",
      () async {
        await withTrace((m) async {
          final modal = CurrentModalValue();
          Core.register(modal);
          Core.register<Scheduler>(MockScheduler());

          final stage = MockStageStore();
          Core.register<StageStore>(stage);

          final account = MockAccountStore();
          when(account.type).thenAnswer((_) => AccountType.libre);
          when(account.isFreemium).thenAnswer((_) => true);
          when(account.account).thenReturn(
            AccountState(
              "mockedmocked",
              JsonAccount(
                id: "mockedmocked",
                activeUntil: null,
                active: false,
                type: AccountType.libre.name,
                attributes: {
                  "freemium": true,
                  "essentials_onboarding_order": "before_paywall",
                },
              ),
            ),
          );
          Core.register<AccountStore>(account);

          final app = MockAppStore();
          final conditions = AppStatusStrategy(accountIsFreemium: true);
          when(app.conditions).thenReturn(conditions);
          Core.register<AppStore>(app);

          Core.register<PlusActor>(MockPlusActor());

          final perm = MockPlatformPermActor();
          Core.register<PlatformPermActor>(perm);

          final payment = MockPaymentActor();
          Core.register<PaymentActor>(payment);

          final ping = MockBlockawebPingValue();
          when(ping.fetch(any, force: true)).thenAnswer((_) async => null);
          when(ping.isPingValidAndActive(null)).thenReturn(false);
          Core.register<BlockawebPingValue>(ping);

          final subject = AppStartStore();

          await expectLater(subject.unpauseApp(m), throwsException);

          expect(modal.present, Modal.onboardSafari);
          verifyNever(payment.openPaymentScreen(any));
        });
      },
    );

    test("onUnpauseAppTrueLibreUserShouldShowPaywall", () async {
      await withTrace((m) async {
        Core.register<Scheduler>(MockScheduler());

        final stage = MockStageStore();
        Core.register<StageStore>(stage);

        final account = MockAccountStore();
        when(account.type).thenAnswer((_) => AccountType.libre);
        when(account.isFreemium).thenAnswer((_) => false); // Not freemium
        Core.register<AccountStore>(account);

        final app = MockAppStore();
        final conditions = AppStatusStrategy(accountIsFreemium: false);
        when(app.conditions).thenReturn(conditions);
        Core.register<AppStore>(app);

        Core.register<PlusActor>(MockPlusActor());

        final perm = MockPlatformPermActor();
        Core.register<PlatformPermActor>(perm);

        final payment = MockPaymentActor();
        Core.register<PaymentActor>(payment);

        final ping = MockBlockawebPingValue();
        when(ping.isPingValidAndActive(any)).thenReturn(false);
        Core.register<BlockawebPingValue>(ping);

        final subject = AppStartStore();

        await subject.unpauseApp(m);

        verify(payment.openPaymentScreen(any)).called(1);
      });
    });
  });

  group("pauseAppLocalFirst", () {
    // Registers the doubles a local-first pause needs; returns the scheduler
    // so tests can run the cloud pause job it was handed.
    Future<MockScheduler> setUpPlus(
      Marker m,
      MockAppStore app,
      MockDeviceStore device,
      MockPlusActor plus,
    ) async {
      when(app.conditions).thenReturn(AppStatusStrategy(accountIsPlus: true));
      Core.register<AppStore>(app);
      Core.register<DeviceStore>(device);
      Core.register<PlusActor>(plus);
      final timer = MockScheduler();
      Core.register<Scheduler>(timer);
      final ping = MockBlockawebPingValue();
      Core.register<BlockawebPingValue>(ping);
      Core.register<Persistence>(Persistence(isSecure: false));
      Core.register<PendingCloudPauseValue>(PendingCloudPauseValue());
      // Persistence outlives a test; start from no pending pause.
      await Core.get<PendingCloudPauseValue>().change(m, false);
      return timer;
    }

    Job lastJob(MockScheduler timer) =>
        verify(timer.addOrUpdate(captureAny, immediate: anyNamed("immediate"))).captured.last
            as Job;

    test("pausesTheAppBeforeStoppingTheVpnAndLeavesTheCloudToAJob", () async {
      await withTrace((m) async {
        final app = MockAppStore();
        final device = MockDeviceStore();
        final plus = MockPlusActor();
        final timer = await setUpPlus(m, app, device, plus);

        await AppStartStore().pauseAppLocalFirst(m);

        // Paused first: a VPN-down status with the cloud on would restart Plus.
        verifyInOrder([app.appPaused(true, m), plus.reactToAppPause(false, m)]);
        verifyNever(app.reconfiguring(any));
        verifyNever(device.setCloudEnabled(any, any, pauseDuration: anyNamed("pauseDuration")));
        expect(lastJob(timer).name, "app:cloudPause");
        expect(await Core.get<PendingCloudPauseValue>().now(), isTrue);
      });
    });

    test("cloudJobRetriesUntilThePauseLands", () async {
      await withTrace((m) async {
        final app = MockAppStore();
        final device = MockDeviceStore();
        final plus = MockPlusActor();
        final timer = await setUpPlus(m, app, device, plus);
        final subject = AppStartStore();
        await subject.pauseAppLocalFirst(m);
        final job = lastJob(timer);

        when(device.setCloudEnabled(any, false)).thenThrow(Exception("captive portal"));
        expect(await job.callback(m), isFalse);
        expect(lastJob(timer).name, "app:cloudPause"); // rescheduled
        expect(await Core.get<PendingCloudPauseValue>().now(), isTrue);

        when(device.setCloudEnabled(any, false)).thenAnswer((_) async {});
        await job.callback(m);
        expect(await Core.get<PendingCloudPauseValue>().now(), isFalse);
        verifyNever(timer.addOrUpdate(any, immediate: anyNamed("immediate")));
      });
    });

    test("anotherPauseWhilePendingDoesNotUndoIt", () async {
      await withTrace((m) async {
        final app = MockAppStore();
        final device = MockDeviceStore();
        final plus = MockPlusActor();
        await setUpPlus(m, app, device, plus);
        final subject = AppStartStore();
        await subject.pauseAppLocalFirst(m);
        when(device.setCloudEnabled(any, false)).thenThrow(Exception("offline"));

        await subject.pauseAppIndefinitely(m);
        await subject.pauseAppUntil(const Duration(minutes: 5), m);

        verifyNever(app.appPaused(false, any));
        verifyNever(device.setCloudEnabled(any, false, pauseDuration: anyNamed("pauseDuration")));
      });
    });

    test("unpauseStopsTheCloudJobAndClearsThePending", () async {
      await withTrace((m) async {
        final app = MockAppStore();
        final device = MockDeviceStore();
        final plus = MockPlusActor();
        final timer = await setUpPlus(m, app, device, plus);
        final perm = MockPlatformPermActor();
        when(perm.isPrivateDnsEnabledFor(any)).thenAnswer((_) => true);
        Core.register<PlatformPermActor>(perm);
        final account = MockAccountStore();
        when(account.type).thenAnswer((_) => AccountType.plus);
        Core.register<AccountStore>(account);
        Core.register<StageStore>(MockStageStore());
        final subject = AppStartStore();
        await subject.pauseAppLocalFirst(m);

        await subject.unpauseApp(m);

        verify(timer.stop(m, "app:cloudPause")).called(1);
        verify(app.appPaused(false, m)).called(1);
        expect(await Core.get<PendingCloudPauseValue>().now(), isFalse);
      });
    });

    test("restartWithAPendingPauseStaysPaused", () async {
      await withTrace((m) async {
        final app = MockAppStore();
        final device = MockDeviceStore();
        final plus = MockPlusActor();
        final timer = await setUpPlus(m, app, device, plus);
        await Core.get<PendingCloudPauseValue>().change(m, true);

        await AppStartStore().startApp(m);

        verifyInOrder([app.appPaused(true, m), app.initStarted(m)]);
        expect(lastJob(timer).name, "app:cloudPause");
      });
    });

    test("startWithNothingSavedLoadsTheFlagAndStarts", () async {
      await withTrace((m) async {
        final app = MockAppStore();
        final device = MockDeviceStore();
        final plus = MockPlusActor();
        when(app.conditions).thenReturn(AppStatusStrategy(accountIsPlus: true));
        Core.register<AppStore>(app);
        Core.register<DeviceStore>(device);
        Core.register<PlusActor>(plus);
        final timer = MockScheduler();
        Core.register<Scheduler>(timer);
        Core.register<Persistence>(Persistence(isSecure: false));
        // A fresh value never read or written yet, as on a cold start.
        Core.register<PendingCloudPauseValue>(PendingCloudPauseValue());

        await AppStartStore().startApp(m).timeout(const Duration(seconds: 5));

        verify(app.initStarted(m)).called(1);
        verifyNever(app.appPaused(any, any));
        verifyNever(timer.addOrUpdate(any, immediate: anyNamed("immediate")));
      });
    });

    test("autoStartAfterARestartWithAPendingPauseStaysPaused", () async {
      await withTrace((m) async {
        Core.register(CurrentModalValue());
        final app = MockAppStore();
        final device = MockDeviceStore();
        final plus = MockPlusActor();
        final timer = await setUpPlus(m, app, device, plus);
        var conditions = AppStatusStrategy(
          accountIsCloud: true,
          accountIsPlus: true,
          cloudPermEnabled: false,
          cloudPermCheckSettled: true,
        );
        when(app.conditions).thenAnswer((_) => conditions);
        when(app.status).thenReturn(AppStatus.deactivated);
        // The cloud never heard of the pause.
        when(device.cloudEnabled).thenReturn(true);
        final account = MockAccountStore();
        when(account.type).thenReturn(AccountType.plus);
        Core.register<AccountStore>(account);
        final stage = MockStageStore();
        when(stage.route).thenReturn(StageRouteState.init().newFg());
        Core.register<StageStore>(stage);
        await Core.get<PendingCloudPauseValue>().change(m, true);

        // Private DNS checks out at startup, before startApp ran.
        final subject = AppStartStore();
        conditions = conditions.update(cloudPermEnabled: true);
        await subject.onAppStatus(m);
        final autoStart = lastJob(timer);
        expect(autoStart.name, "app:autoStart");

        expect(await autoStart.callback(m), isFalse);
        verifyNever(plus.reactToAppPause(true, any));
        verifyNever(app.appPaused(false, any));
      });
    });

    test("autoStartSeesAPauseMadeAfterStartup", () async {
      await withTrace((m) async {
        Core.register(CurrentModalValue());
        final app = MockAppStore();
        final device = MockDeviceStore();
        final plus = MockPlusActor();
        final timer = await setUpPlus(m, app, device, plus);
        var conditions = AppStatusStrategy(
          accountIsCloud: true,
          accountIsPlus: true,
          cloudPermEnabled: false,
          cloudPermCheckSettled: true,
        );
        when(app.conditions).thenAnswer((_) => conditions);
        when(app.status).thenReturn(AppStatus.deactivated);
        when(device.cloudEnabled).thenReturn(true);
        final account = MockAccountStore();
        when(account.type).thenReturn(AccountType.plus);
        Core.register<AccountStore>(account);
        final stage = MockStageStore();
        when(stage.route).thenReturn(StageRouteState.init().newFg());
        Core.register<StageStore>(stage);

        // Startup loads "not pending", then the user pauses from the prompt.
        final subject = AppStartStore();
        await subject.startApp(m);
        await subject.pauseAppLocalFirst(m);
        clearInteractions(app);
        clearInteractions(plus);

        conditions = conditions.update(cloudPermEnabled: true);
        await subject.onAppStatus(m);
        expect(await lastJob(timer).callback(m), isFalse);
        verifyNever(plus.reactToAppPause(true, any));
        verifyNever(app.appPaused(false, any));
      });
    });

    test("aFailedAttemptDuringUnpauseDoesNotRearm", () async {
      await withTrace((m) async {
        final app = MockAppStore();
        final device = MockDeviceStore();
        final plus = MockPlusActor();
        final timer = await setUpPlus(m, app, device, plus);
        final perm = MockPlatformPermActor();
        when(perm.isPrivateDnsEnabledFor(any)).thenAnswer((_) => true);
        Core.register<PlatformPermActor>(perm);
        final account = MockAccountStore();
        when(account.type).thenAnswer((_) => AccountType.plus);
        Core.register<AccountStore>(account);
        Core.register<StageStore>(MockStageStore());
        final subject = AppStartStore();
        await subject.pauseAppLocalFirst(m);
        final job = lastJob(timer);

        // The attempt is in flight when the user resumes, then fails.
        final attempt = Completer<void>();
        when(device.setCloudEnabled(any, false)).thenAnswer((_) => attempt.future);
        final running = job.callback(m);
        final resuming = subject.unpauseApp(m);
        attempt.completeError(Exception("captive portal"));
        await running;
        await resuming;

        verifyNever(timer.addOrUpdate(any, immediate: anyNamed("immediate")));
        // Refreshed first, in case the failed attempt paused the cloud anyway.
        verify(device.fetch(any, force: true)).called(1);
        expect(await Core.get<PendingCloudPauseValue>().now(), isFalse);
      });
    });

    test("fallsBackToTheNormalPauseWithoutPlus", () async {
      await withTrace((m) async {
        final app = MockAppStore();
        final device = MockDeviceStore();
        final plus = MockPlusActor();
        await setUpPlus(m, app, device, plus);
        when(app.conditions).thenReturn(AppStatusStrategy(accountIsPlus: false));

        await AppStartStore().pauseAppLocalFirst(m);

        verify(device.setCloudEnabled(m, false, pauseDuration: null)).called(1);
        expect(await Core.get<PendingCloudPauseValue>().now(), isFalse);
      });
    });
  });
}
