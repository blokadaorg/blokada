import 'package:common/src/features/funnel/domain/funnel.dart';
import 'dart:convert';

import 'package:common/src/features/link/domain/link.dart';
import 'package:common/src/features/notification/domain/notification.dart';
import 'package:common/src/features/payment/domain/payment.dart';
import 'package:common/src/features/support/domain/support.dart';
import 'package:common/src/core/core.dart';
import 'package:common/src/platform/account/account.dart';
import 'package:common/src/platform/account/api.dart';
import 'package:common/src/platform/account/refresh/refresh.dart';
import 'package:common/src/platform/device/device.dart';
import 'package:common/src/platform/stage/stage.dart';
import 'package:common/src/shared/navigation.dart';
import 'package:common/src/shared/layout/detail_pane_host.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/annotations.dart';
import 'package:mockito/mockito.dart';

import '../../tools.dart';
@GenerateNiceMocks([
  MockSpec<NotificationChannel>(),
  MockSpec<StageStore>(),
  MockSpec<AccountStore>(),
])
import 'notification_test.mocks.dart';


/// Swallows pane-routed paths like the old Navigation.openInTablet test
/// stub did; Navigation.open records lastPath itself before dispatching.
class _CatchAllPaneHost implements DetailPaneHandle {
  @override
  bool get isActive => true;

  @override
  bool accepts(Paths path) => true;

  @override
  void show(Paths path, Object? arguments) {}
}

class _RecordingFunnel extends FunnelActor {
  _RecordingFunnel() : super(enabled: true);

  final events = <FunnelEvent>[];
  final waited = <FunnelEvent>[];

  @override
  Future<void> send(Marker m, FunnelEvent event, {bool wait = false}) async {
    events.add(event);
    if (wait) waited.add(event);
  }
}

void main() {
  group("command", () {
    test("does not register legacy apple token command", () {
      final command = NotificationCommand();
      final names = command.onRegisterCommands().map((it) => it.name).toList();

      expect(names, contains("FCMNOTIFICATIONTOKEN"));
      expect(names, isNot(contains("APPLENOTIFICATIONTOKEN")));
    });
  });

  group("binder", () {
    test("onNotificationEvent", () async {
      await withTrace((m) async {
        Core.register<AccountStore>(MockAccountStore());
        Core.register<StageStore>(MockStageStore());
        Core.register<PaymentActor>(_FakePaymentActor());

        Core.register(NotificationsValue());

        final store = NotificationActor();
        Core.register<NotificationActor>(store);

        final ops = MockNotificationChannel();
        Core.register<NotificationChannel>(ops);

        verifyNever(ops.doShow(any, any, any));

        await store.show(NotificationId.accountExpired, m);
        verify(ops.doShow(any, any, any)).called(1);
      });
    });

    test("handleFcmEvent uses schedule hint hour when provided", () async {
      await withTrace((m) async {
        Core.register<AccountStore>(_accountStoreWithAccount());
        Core.register<StageStore>(MockStageStore());
        Core.register<PaymentActor>(_FakePaymentActor());
        Core.register(NotificationsValue());
        Core.register<WeeklyReportActor>(_FakeWeeklyReportActor(_weeklyEvent()));

        final ops = MockNotificationChannel();
        Core.register<NotificationChannel>(ops);

        final store = NotificationActor();
        Core.register<NotificationActor>(store);

        final payload = jsonEncode({
          "v": "1",
          "type": "weekly_update",
          "event_id": "evt-1",
          "schedule_hint": "20",
        });

        await store.handleFcmEvent(m, payload);

        final captured = verify(ops.doShow(any, captureAny, any)).captured;
        final scheduledAt = DateTime.parse(captured[0] as String).toLocal();
        expect(scheduledAt.hour, 20);
        expect(scheduledAt.minute, 0);
        expect(scheduledAt.second, 0);
      });
    });

    test("handleFcmEvent schedules immediately when hint is missing", () async {
      await withTrace((m) async {
        Core.register<AccountStore>(_accountStoreWithAccount());
        Core.register<StageStore>(MockStageStore());
        Core.register<PaymentActor>(_FakePaymentActor());
        Core.register(NotificationsValue());
        Core.register<WeeklyReportActor>(_FakeWeeklyReportActor(_weeklyEvent()));

        final ops = MockNotificationChannel();
        Core.register<NotificationChannel>(ops);

        final store = NotificationActor();
        Core.register<NotificationActor>(store);

        final payload = jsonEncode({
          "v": "1",
          "type": "weekly_update",
          "event_id": "evt-1",
        });

        final start = DateTime.now();
        await store.handleFcmEvent(m, payload);

        final captured = verify(ops.doShow(any, captureAny, any)).captured;
        final scheduledAt = DateTime.parse(captured[0] as String).toLocal();
        expect(scheduledAt.isAfter(start), isTrue);
        expect(scheduledAt.difference(start), lessThan(const Duration(seconds: 20)));
      });
    });

    test("OPT_OUT action opens settings and defers the toggle flip until consumed", () async {
      await withTrace((m) async {
        await CoreModule().create();
        Core.register<AccountStore>(_accountStoreWithAccount());
        final stage = MockStageStore();
        when(stage.route).thenReturn(StageRouteState.init().newFg());
        Core.register<StageStore>(stage);
        Core.register<PaymentActor>(_FakePaymentActor());
        Core.register(NotificationsValue());
        Core.register<WeeklyReportActor>(_FakeWeeklyReportActor(_weeklyEvent()));

        final optOutValue = WeeklyReportOptOutValue();
        await optOutValue.fetch(m);
        Core.register<WeeklyReportOptOutValue>(optOutValue);

        final fakeApi = _FakeNotificationApi();
        Core.register<NotificationApi>(fakeApi);

        final ops = MockNotificationChannel();
        Core.register<NotificationChannel>(ops);

        final store = NotificationActor();
        Core.register<NotificationActor>(store);
        Navigation.lastPath = null;
        final hosts = DetailPaneHosts();
        hosts.register(_CatchAllPaneHost());
        Core.register<DetailPaneHosts>(hosts);

        await store.notificationTapped(m, "weeklyReport|OPT_OUT");

        expect(Navigation.lastPath, Paths.settings,
            reason: "user should land on settings to see the toggle move");
        expect(await optOutValue.now(), isFalse,
            reason: "toggle should still be enabled until settings consumes the pending flag");
        expect(fakeApi.putConfigCalls, isEmpty,
            reason: "backend should not be told yet — the screen has to render first");

        final consumed = await store.consumePendingOptOutFromNotification(m);
        expect(consumed, isTrue,
            reason: "pending opt-out should be claimed by the settings screen");

        expect(await optOutValue.now(), isTrue,
            reason: "opt-out should be persisted locally after consume");
        expect(fakeApi.putConfigCalls, equals([true]),
            reason: "backend should be told the user opted out after consume");

        final consumedAgain = await store.consumePendingOptOutFromNotification(m);
        expect(consumedAgain, isFalse,
            reason: "second consume is a no-op so plain settings opens do not flip the toggle");
        expect(fakeApi.putConfigCalls, equals([true]),
            reason: "no extra PUT on a no-op consume");

        verifyNever(ops.doShow(any, any, any));
      });
    });

    test("handleFcmEvent skips weekly update when event has no in-app marker",
        () async {
      await withTrace((m) async {
        Core.register<AccountStore>(_accountStoreWithAccount());
        Core.register<StageStore>(MockStageStore());
        Core.register<PaymentActor>(_FakePaymentActor());
        Core.register(NotificationsValue());
        // Event has no toplistHighlight and no deltaPercent → isPostable=false.
        final notPostable = WeeklyReportEvent(
          id: "event-id",
          title: "Weekly report",
          body: "Traffic changed",
          type: WeeklyReportEventType.toplistChange,
          icon: WeeklyReportIcon.chart,
          score: 1,
          generatedAt: DateTime.now().toUtc(),
        );
        Core.register<WeeklyReportActor>(_FakeWeeklyReportActor(notPostable));

        final ops = MockNotificationChannel();
        Core.register<NotificationChannel>(ops);

        final store = NotificationActor();
        Core.register<NotificationActor>(store);

        final payload = jsonEncode({
          "v": "1",
          "type": "weekly_update",
          "event_id": "evt-not-postable",
        });

        await store.handleFcmEvent(m, payload);

        verifyNever(ops.doShow(any, any, any));
      });
    });

    test("handleFcmEvent handles account expiry without weekly notification", () async {
      await withTrace((m) async {
        Core.register<AccountStore>(_accountStoreWithAccount());
        Core.register<StageStore>(MockStageStore());
        Core.register<PaymentActor>(_FakePaymentActor());
        Core.register(NotificationsValue());
        final accountRefresh = _FakeAccountRefreshStore();
        Core.register<AccountRefreshStore>(accountRefresh);

        final ops = MockNotificationChannel();
        Core.register<NotificationChannel>(ops);

        final store = NotificationActor();
        Core.register<NotificationActor>(store);

        final payload = jsonEncode({
          "v": "1",
          "type": "account_expiry",
          "event_id": "evt-account-expiry",
        });

        await store.handleFcmEvent(m, payload);

        expect(accountRefresh.onAccountExpiryEvents, 1);
        verifyNever(ops.doShow(any, any, any));
      });
    });

    test("handleFcmEvent skips weekly update when account is unavailable", () async {
      await withTrace((m) async {
        Core.register<AccountStore>(AccountStore());
        Core.register<StageStore>(MockStageStore());
        Core.register(NotificationsValue());
        final weeklyReport = _FakeWeeklyReportActor(_weeklyEvent());
        Core.register<WeeklyReportActor>(weeklyReport);

        final ops = MockNotificationChannel();
        Core.register<NotificationChannel>(ops);

        final store = NotificationActor();
        Core.register<NotificationActor>(store);

        final payload = jsonEncode({
          "v": "1",
          "type": "weekly_update",
          "event_id": "evt-1",
        });

        await store.handleFcmEvent(m, payload);

        expect(weeklyReport.refreshCalls, 0);
        verifyNever(ops.doShow(any, any, any));
      });
    });

    test("handleFcmEvent skips account expiry when account is unavailable", () async {
      await withTrace((m) async {
        Core.register<AccountStore>(AccountStore());
        Core.register<StageStore>(MockStageStore());
        Core.register(NotificationsValue());
        Core.register<WeeklyReportActor>(_FakeWeeklyReportActor(_weeklyEvent()));
        final accountRefresh = _FakeAccountRefreshStore();
        Core.register<AccountRefreshStore>(accountRefresh);

        final ops = MockNotificationChannel();
        Core.register<NotificationChannel>(ops);

        final store = NotificationActor();
        Core.register<NotificationActor>(store);

        final payload = jsonEncode({
          "v": "1",
          "type": "account_expiry",
          "event_id": "evt-account-expiry",
        });

        await store.handleFcmEvent(m, payload);

        expect(accountRefresh.onAccountExpiryEvents, 0);
        verifyNever(ops.doShow(any, any, any));
      });
    });

    test("notification tap queues privacy pulse navigation while app is backgrounded", () async {
      await withTrace((m) async {
        final stage = MockStageStore();
        when(stage.route).thenReturn(StageRouteState.init());
        Core.register<StageStore>(stage);
        Core.register<AccountStore>(MockAccountStore());
        Core.register<PaymentActor>(_FakePaymentActor());
        Core.register<DeviceStore>(_MockDeviceStore());
        Core.register(NotificationsValue());
        Core.register<WeeklyReportActor>(_FakeWeeklyReportActor(_weeklyEvent()));

        final ops = MockNotificationChannel();
        Core.register<NotificationChannel>(ops);

        final store = NotificationActor();
        Core.register<NotificationActor>(store);
        Navigation.lastPath = null;

        await store.notificationTapped(m, NotificationId.weeklyReport.name);

        expect(Navigation.lastPath, isNull);
      });
    });

    test("notification tap opens privacy pulse after app becomes foreground", () async {
      await withTrace((m) async {
        final stage = MockStageStore();
        when(stage.route).thenReturn(StageRouteState.init());
        Core.register<StageStore>(stage);
        Core.register<AccountStore>(MockAccountStore());
        Core.register<PaymentActor>(_FakePaymentActor());
        Core.register(NotificationsValue());
        Core.register<WeeklyReportActor>(_FakeWeeklyReportActor(_weeklyEvent()));

        final ops = MockNotificationChannel();
        Core.register<NotificationChannel>(ops);

        final store = NotificationActor();
        Core.register<NotificationActor>(store);
        Navigation.lastPath = null;

        await store.notificationTapped(m, NotificationId.weeklyReport.name);
        await store.onRouteChanged(StageRouteState.init().newFg(), m);

        expect(Navigation.lastPath, Paths.privacyPulse);
      });
    });

    test("weekly report tap replaced before it opens counts no pulse open", () async {
      await withTrace((m) async {
        final stage = MockStageStore();
        when(stage.route).thenReturn(StageRouteState.init());
        Core.register<StageStore>(stage);
        Core.register<AccountStore>(MockAccountStore());
        Core.register<PaymentActor>(_FakePaymentActor());
        Core.register(NotificationsValue());
        Core.register<WeeklyReportActor>(_FakeWeeklyReportActor(_weeklyEvent()));
        Core.register<NotificationChannel>(MockNotificationChannel());
        final funnel = _RecordingFunnel();
        Core.register<FunnelActor>(funnel);

        final store = NotificationActor();
        Core.register<NotificationActor>(store);
        Navigation.lastPath = null;

        // A later tap replaces the queued Privacy Pulse before it opens.
        await store.notificationTapped(m, NotificationId.weeklyReport.name);
        await store.notificationTapped(m, NotificationId.activityLoggingReminder.name);
        expect(funnel.events, isEmpty);
        await store.onRouteChanged(StageRouteState.init().newFg(), m);
        expect(Navigation.lastPath, Paths.settingsRetention);
        expect(funnel.events, isEmpty);
      });
    });

    test("weekly report tap counts a pulse open when it opens", () async {
      await withTrace((m) async {
        final stage = MockStageStore();
        when(stage.route).thenReturn(StageRouteState.init());
        Core.register<StageStore>(stage);
        Core.register<AccountStore>(MockAccountStore());
        Core.register<PaymentActor>(_FakePaymentActor());
        Core.register(NotificationsValue());
        Core.register<WeeklyReportActor>(_FakeWeeklyReportActor(_weeklyEvent()));
        Core.register<NotificationChannel>(MockNotificationChannel());
        final funnel = _RecordingFunnel();
        Core.register<FunnelActor>(funnel);

        final store = NotificationActor();
        Core.register<NotificationActor>(store);
        Navigation.lastPath = null;

        // Lets Navigation.open succeed without a navigator.
        final hosts = DetailPaneHosts();
        hosts.register(_CatchAllPaneHost());
        Core.register<DetailPaneHosts>(hosts);

        await store.notificationTapped(m, NotificationId.weeklyReport.name);
        expect(funnel.events, isEmpty);
        await store.onRouteChanged(StageRouteState.init().newFg(), m);
        expect(Navigation.lastPath, Paths.privacyPulse);
        expect(funnel.events, [FunnelEvent.pulseOpenedPush]);
      });
    });

    test("notification tap opens privacy pulse on actor start if app is already foreground",
        () async {
      await withTrace((m) async {
        final stage = MockStageStore();
        var route = StageRouteState.init();
        when(stage.route).thenAnswer((_) => route);
        Core.register<StageStore>(stage);
        Core.register<AccountStore>(MockAccountStore());
        Core.register<PaymentActor>(_FakePaymentActor());
        Core.register<DeviceStore>(_MockDeviceStore());
        Core.register(NotificationsValue());
        Core.register<WeeklyReportActor>(_FakeWeeklyReportActor(_weeklyEvent()));

        final ops = MockNotificationChannel();
        Core.register<NotificationChannel>(ops);

        final store = NotificationActor();
        Core.register<NotificationActor>(store);
        Navigation.lastPath = null;
        final hosts = DetailPaneHosts();
        hosts.register(_CatchAllPaneHost());
        Core.register<DetailPaneHosts>(hosts);
        var opened = 0;
        Navigation.onNavigated = (_) {
          opened++;
        };

        await store.notificationTapped(m, NotificationId.weeklyReport.name);
        expect(Navigation.lastPath, isNull);

        route = StageRouteState.init().newFg();
        await store.onStart(m);

        expect(opened, 1);
        expect(Navigation.lastPath, Paths.privacyPulse);
        Navigation.onNavigated = (_) {};
      });
    });

    test("account rescue tap survives a cold start until the app is foreground", () async {
      await withTrace((m) async {
        final stage = MockStageStore();
        var route = StageRouteState.init();
        when(stage.route).thenAnswer((_) => route);
        when(stage.openLink(any, any)).thenAnswer((_) async {});
        Core.register<StageStore>(stage);
        Core.register<AccountStore>(MockAccountStore());
        Core.register<DeviceStore>(_MockDeviceStore());
        Core.register<PaymentActor>(_FakePaymentActor());
        Core.register(NotificationsValue());
        Core.register<WeeklyReportActor>(_FakeWeeklyReportActor(_weeklyEvent()));

        final ops = MockNotificationChannel();
        Core.register<NotificationChannel>(ops);

        final store = NotificationActor();
        Core.register<NotificationActor>(store);

        await store.notificationTapped(m, NotificationId.accountRescue.name);
        verifyNever(stage.openLink(LinkId.manageSubscriptions, any));

        route = StageRouteState.init().newFg();
        await store.onStart(m);
        await Future<void>.delayed(Duration.zero);

        verify(stage.openLink(LinkId.manageSubscriptions, any)).called(1);
      });
    });

    test("support reply tap opens the chat sheet once the app is foreground", () async {
      await withTrace((m) async {
        final stage = MockStageStore();
        var route = StageRouteState.init();
        when(stage.route).thenAnswer((_) => route);
        Core.register<StageStore>(stage);
        Core.register<AccountStore>(MockAccountStore());
        Core.register<DeviceStore>(_MockDeviceStore());
        Core.register<PaymentActor>(_FakePaymentActor());
        Core.register(NotificationsValue());
        Core.register<WeeklyReportActor>(_FakeWeeklyReportActor(_weeklyEvent()));
        final support = _FakeSupportActor();
        Core.register<SupportActor>(support);

        final ops = MockNotificationChannel();
        Core.register<NotificationChannel>(ops);

        final store = NotificationActor();
        Core.register<NotificationActor>(store);

        await store.notificationTapped(m, NotificationId.supportNewMessage.name);
        expect(support.sheetsOpened, 0);

        route = StageRouteState.init().newFg();
        await store.onStart(m);
        await Future<void>.delayed(Duration.zero);

        expect(support.sheetsOpened, 1);
      });
    });

    test("notification tap does not queue privacy pulse navigation when already on privacy pulse",
        () async {
      await withTrace((m) async {
        final stage = MockStageStore();
        when(stage.route).thenReturn(StageRouteState.init());
        Core.register<StageStore>(stage);
        Core.register<AccountStore>(MockAccountStore());
        Core.register<PaymentActor>(_FakePaymentActor());
        Core.register(NotificationsValue());
        Core.register<WeeklyReportActor>(_FakeWeeklyReportActor(_weeklyEvent()));

        final ops = MockNotificationChannel();
        Core.register<NotificationChannel>(ops);

        final store = NotificationActor();
        Core.register<NotificationActor>(store);
        Navigation.lastPath = Paths.privacyPulse;
        var opened = 0;
        Navigation.onNavigated = (_) {
          opened++;
        };

        await store.notificationTapped(m, NotificationId.weeklyReport.name);
        Navigation.lastPath = null;
        await store.onRouteChanged(StageRouteState.init().newFg(), m);

        expect(opened, 0);
        expect(Navigation.lastPath, isNull);
        Navigation.onNavigated = (_) {};
      });
    });

    test("non-restore payment schedules activity logging reminder when retention is disabled",
        () async {
      await withTrace((m) async {
        final stage = MockStageStore();
        when(stage.route).thenReturn(StageRouteState.init());
        final payment = _FakePaymentActor();
        final device = _FakeDeviceStore()..retentionValue = "";

        Core.register<StageStore>(stage);
        Core.register<AccountStore>(MockAccountStore());
        Core.register<DeviceStore>(device);
        Core.register<PaymentActor>(payment);
        Core.register(NotificationsValue());
        Core.register<WeeklyReportActor>(_FakeWeeklyReportActor(_weeklyEvent()));

        final ops = MockNotificationChannel();
        Core.register<NotificationChannel>(ops);

        final store = NotificationActor();
        Core.register<NotificationActor>(store);

        await store.onStart(m);
        await payment.emitValue(paymentSuccessful, false, m);

        final captured = verify(ops.doShow(
          NotificationId.activityLoggingReminder.name,
          captureAny,
          "notification activity logging reminder body".i18n,
        )).captured;
        final scheduledAt = DateTime.parse(captured.single as String).toLocal();
        final delay = scheduledAt.difference(DateTime.now());
        expect(delay.inMinutes, inInclusiveRange(3 * 24 * 60 - 2, 3 * 24 * 60));
      });
    });

    test("restore payment does not schedule activity logging reminder", () async {
      await withTrace((m) async {
        final stage = MockStageStore();
        when(stage.route).thenReturn(StageRouteState.init());
        final payment = _FakePaymentActor();
        final device = _FakeDeviceStore()..retentionValue = "";

        Core.register<StageStore>(stage);
        Core.register<AccountStore>(MockAccountStore());
        Core.register<DeviceStore>(device);
        Core.register<PaymentActor>(payment);
        Core.register(NotificationsValue());
        Core.register<WeeklyReportActor>(_FakeWeeklyReportActor(_weeklyEvent()));

        final ops = MockNotificationChannel();
        Core.register<NotificationChannel>(ops);

        final store = NotificationActor();
        Core.register<NotificationActor>(store);

        await store.onStart(m);
        await payment.emitValue(paymentSuccessful, true, m);

        verifyNever(ops.doShow(NotificationId.activityLoggingReminder.name, any, any));
      });
    });

    test("enabled retention does not schedule activity logging reminder", () async {
      await withTrace((m) async {
        final stage = MockStageStore();
        when(stage.route).thenReturn(StageRouteState.init());
        final payment = _FakePaymentActor();
        final device = _FakeDeviceStore()..retentionValue = "24h";

        Core.register<StageStore>(stage);
        Core.register<AccountStore>(MockAccountStore());
        Core.register<DeviceStore>(device);
        Core.register<PaymentActor>(payment);
        Core.register(NotificationsValue());
        Core.register<WeeklyReportActor>(_FakeWeeklyReportActor(_weeklyEvent()));

        final ops = MockNotificationChannel();
        Core.register<NotificationChannel>(ops);

        final store = NotificationActor();
        Core.register<NotificationActor>(store);

        await store.onStart(m);
        await payment.emitValue(paymentSuccessful, false, m);

        verifyNever(ops.doShow(NotificationId.activityLoggingReminder.name, any, any));
        verify(ops.doCancel(NotificationId.activityLoggingReminder.name)).called(1);
      });
    });

    test("enabling retention cancels pending activity logging reminder", () async {
      await withTrace((m) async {
        final stage = MockStageStore();
        when(stage.route).thenReturn(StageRouteState.init());
        final payment = _FakePaymentActor();
        final device = _FakeDeviceStore()..retentionValue = "";

        Core.register<StageStore>(stage);
        Core.register<AccountStore>(MockAccountStore());
        Core.register<DeviceStore>(device);
        Core.register<PaymentActor>(payment);
        Core.register(NotificationsValue());
        Core.register<WeeklyReportActor>(_FakeWeeklyReportActor(_weeklyEvent()));

        final ops = MockNotificationChannel();
        Core.register<NotificationChannel>(ops);

        final store = NotificationActor();
        Core.register<NotificationActor>(store);

        await store.onStart(m);
        await payment.emitValue(paymentSuccessful, false, m);
        device.retentionValue = "24h";
        await device.emit(deviceChanged, "device-tag", m);

        verify(ops.doCancel(NotificationId.activityLoggingReminder.name)).called(1);
      });
    });

    test("activity logging reminder tap opens retention settings", () async {
      await withTrace((m) async {
        final stage = MockStageStore();
        when(stage.route).thenReturn(StageRouteState.init().newFg());
        Core.register<StageStore>(stage);
        Core.register<AccountStore>(MockAccountStore());
        Core.register<DeviceStore>(_MockDeviceStore());
        Core.register<PaymentActor>(_FakePaymentActor());
        Core.register(NotificationsValue());
        Core.register<WeeklyReportActor>(_FakeWeeklyReportActor(_weeklyEvent()));

        final ops = MockNotificationChannel();
        Core.register<NotificationChannel>(ops);

        final store = NotificationActor();
        Core.register<NotificationActor>(store);
        Navigation.lastPath = null;
        final hosts = DetailPaneHosts();
        hosts.register(_CatchAllPaneHost());
        Core.register<DetailPaneHosts>(hosts);

        await store.notificationTapped(m, NotificationId.activityLoggingReminder.name);

        expect(Navigation.lastPath, Paths.settingsRetention);
      });
    });

    test("activity logging reminder tap defers navigation until app is foreground", () async {
      await withTrace((m) async {
        final stage = MockStageStore();
        when(stage.route).thenReturn(StageRouteState.init());
        Core.register<StageStore>(stage);
        Core.register<AccountStore>(MockAccountStore());
        Core.register<DeviceStore>(_MockDeviceStore());
        Core.register<PaymentActor>(_FakePaymentActor());
        Core.register(NotificationsValue());
        Core.register<WeeklyReportActor>(_FakeWeeklyReportActor(_weeklyEvent()));

        final ops = MockNotificationChannel();
        Core.register<NotificationChannel>(ops);

        final store = NotificationActor();
        Core.register<NotificationActor>(store);
        Navigation.lastPath = null;
        final hosts = DetailPaneHosts();
        hosts.register(_CatchAllPaneHost());
        Core.register<DetailPaneHosts>(hosts);

        await store.notificationTapped(m, NotificationId.activityLoggingReminder.name);
        expect(Navigation.lastPath, isNull);

        when(stage.route).thenReturn(StageRouteState.init().newFg());
        await store.onRouteChanged(StageRouteState.init().newFg(), m);

        expect(Navigation.lastPath, Paths.settingsRetention);
      });
    });
  });

  group("resolveNotificationScheduleHint", () {
    final now = DateTime(2026, 2, 20, 10, 15, 0);

    test("returns today at requested hour when still in future", () {
      final scheduled = resolveNotificationScheduleHint("20", now);
      expect(scheduled, DateTime(2026, 2, 20, 20, 0, 0));
    });

    test("returns next day at requested hour when hour already passed", () {
      final scheduled = resolveNotificationScheduleHint("08", now);
      expect(scheduled, DateTime(2026, 2, 21, 8, 0, 0));
    });

    test("returns null for invalid or absent hints", () {
      final hints = [null, "", "  ", "abc", "-1", "24"];
      for (final hint in hints) {
        expect(resolveNotificationScheduleHint(hint, now), isNull);
      }
    });
  });

  group("weekly report outcome signals", () {
    final payload = jsonEncode({"v": "1", "type": "weekly_update", "event_id": "evt-1"});

    Future<(_RecordingFunnel, MockNotificationChannel)> setUpFcm({
      AccountStore? account,
      WeeklyReportActor? weeklyReport,
    }) async {
      Core.register<AccountStore>(account ?? _accountStoreWithAccount());
      Core.register<StageStore>(MockStageStore());
      Core.register<PaymentActor>(_FakePaymentActor());
      Core.register(NotificationsValue());
      Core.register<WeeklyReportActor>(weeklyReport ?? _FakeWeeklyReportActor(_weeklyEvent()));
      final ops = MockNotificationChannel();
      Core.register<NotificationChannel>(ops);
      final funnel = _RecordingFunnel();
      Core.register<FunnelActor>(funnel);
      Core.register<NotificationActor>(NotificationActor());
      return (funnel, ops);
    }

    test("posted, and awaited for the background wake", () async {
      await withTrace((m) async {
        final (funnel, _) = await setUpFcm();
        await Core.get<NotificationActor>().handleFcmEvent(m, payload);
        expect(funnel.events, [FunnelEvent.weeklyReportPosted]);
        expect(funnel.waited, [FunnelEvent.weeklyReportPosted]);
      });
    });

    test("no account", () async {
      await withTrace((m) async {
        final (funnel, _) = await setUpFcm(account: AccountStore());
        await Core.get<NotificationActor>().handleFcmEvent(m, payload);
        expect(funnel.waited, [FunnelEvent.weeklyReportNoAccount]);
      });
    });

    test("no event", () async {
      await withTrace((m) async {
        final (funnel, _) =
            await setUpFcm(weeklyReport: _ScriptedWeeklyReportActor(() async => null));
        await Core.get<NotificationActor>().handleFcmEvent(m, payload);
        expect(funnel.waited, [FunnelEvent.weeklyReportNoEvent]);
      });
    });

    test("not postable", () async {
      await withTrace((m) async {
        final notPostable = WeeklyReportEvent(
          id: "event-id",
          title: "Weekly report",
          body: "Traffic changed",
          type: WeeklyReportEventType.toplistChange,
          icon: WeeklyReportIcon.chart,
          score: 1,
          generatedAt: DateTime.now().toUtc(),
        );
        final (funnel, _) = await setUpFcm(weeklyReport: _FakeWeeklyReportActor(notPostable));
        await Core.get<NotificationActor>().handleFcmEvent(m, payload);
        expect(funnel.waited, [FunnelEvent.weeklyReportNotPostable]);
      });
    });

    // The shapes pigeon gives each platform's error (Kotlin: class name and
    // toString(); Swift: the String error as the code).
    for (final (platform, error) in [
      (
        "android",
        PlatformException(
          code: "Exception",
          message: "java.lang.Exception: not scheduling weeklyReport: "
              "notifications are disabled for the app",
        ),
      ),
      ("ios", PlatformException(code: "unauthorized for notifications: 1", message: "String")),
    ]) {
      test("blocked by the OS on $platform", () async {
        await withTrace((m) async {
          final (funnel, ops) = await setUpFcm();
          when(ops.doShow(any, any, any)).thenThrow(error);
          await expectLater(
            Core.get<NotificationActor>().handleFcmEvent(m, payload),
            throwsA(isA<PlatformException>()),
          );
          expect(funnel.waited, [FunnelEvent.weeklyReportBlocked]);
        });
      });
    }

    test("failed scheduling", () async {
      await withTrace((m) async {
        final (funnel, ops) = await setUpFcm();
        when(ops.doShow(any, any, any)).thenThrow(PlatformException(
            code: "Exception", message: "java.lang.Exception: invalid weekly report payload"));
        await expectLater(
          Core.get<NotificationActor>().handleFcmEvent(m, payload),
          throwsA(isA<PlatformException>()),
        );
        expect(funnel.waited, [FunnelEvent.weeklyReportFailed]);
      });
    });

    test("failed generating the pick", () async {
      await withTrace((m) async {
        final (funnel, _) = await setUpFcm(
          weeklyReport: _ScriptedWeeklyReportActor(() async => throw Exception("stats down")),
        );
        await expectLater(Core.get<NotificationActor>().handleFcmEvent(m, payload), throwsException);
        expect(funnel.waited, [FunnelEvent.weeklyReportFailed]);
      });
    });

    test("other push types send no weekly outcome", () async {
      await withTrace((m) async {
        final (funnel, _) = await setUpFcm(account: AccountStore());
        await Core.get<NotificationActor>()
            .handleFcmEvent(m, jsonEncode({"v": "1", "type": "account_expiry"}));
        expect(funnel.events, isEmpty);
      });
    });
  });
}

class _ScriptedWeeklyReportActor extends WeeklyReportActor {
  final Future<WeeklyReportEvent?> Function() pick;

  _ScriptedWeeklyReportActor(this.pick);

  @override
  Future<WeeklyReportEvent?> refreshAndPickForNotification(Marker m) => pick();
}

WeeklyReportEvent _weeklyEvent() {
  return WeeklyReportEvent(
    id: "event-id",
    title: "Weekly report",
    body: "Traffic changed",
    type: WeeklyReportEventType.toplistChange,
    icon: WeeklyReportIcon.chart,
    score: 1,
    generatedAt: DateTime.now().toUtc(),
    // Required for isPostable so handleFcmEvent will actually schedule.
    toplistHighlight: const WeeklyReportToplistHighlight(
      name: "tracker.example",
      blocked: true,
      newRank: 1,
    ),
  );
}

AccountStore _accountStoreWithAccount() {
  final store = AccountStore();
  store.account = AccountState(
    "acc-1",
    JsonAccount(
      id: "acc-1",
      activeUntil: "2026-03-10T10:00:00.000Z",
      active: true,
      type: "plus",
    ),
  );
  return store;
}

class _FakeNotificationApi extends NotificationApi {
  final List<bool> putConfigCalls = [];

  @override
  Future<JsonNotificationConfig> getConfig(Marker m) async {
    return JsonNotificationConfig(optOut: false);
  }

  @override
  Future<void> putConfig(bool optOut, Marker m) async {
    putConfigCalls.add(optOut);
  }
}

class _FakeWeeklyReportActor extends WeeklyReportActor {
  final WeeklyReportEvent event;
  int refreshCalls = 0;

  _FakeWeeklyReportActor(this.event);

  @override
  Future<WeeklyReportEvent?> refreshAndPickForNotification(Marker m) async {
    refreshCalls++;
    return event;
  }
}

class _FakeAccountRefreshStore extends Mock implements AccountRefreshStore {
  int onAccountExpiryEvents = 0;

  @override
  Future<void> onAccountExpiryEvent(Marker m) async {
    onAccountExpiryEvents++;
  }
}

class _MockDeviceStore extends Mock implements DeviceStore {}

class _FakeSupportActor extends SupportActor {
  var sheetsOpened = 0;

  @override
  Future<void> openSheet(Marker m) async {
    sheetsOpened++;
  }
}

class _FakePaymentActor extends PaymentActor {
  _FakePaymentActor() {
    willAcceptOnValue(paymentSuccessful, [paymentClosed]);
  }
}

class _FakeDeviceStore extends Mock with Logging, Emitter implements DeviceStore {
  String? retentionValue;

  _FakeDeviceStore() {
    willAcceptOn([deviceChanged]);
  }

  @override
  String? get retention => retentionValue;

  @override
  Future<void> fetch(Marker m, {bool force = false}) async {}
}
