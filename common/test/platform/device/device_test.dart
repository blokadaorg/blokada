import 'dart:async';

import 'package:common/src/core/core.dart';
import 'package:common/src/features/account/domain/account.dart';
import 'package:common/src/features/api/domain/api.dart';
import 'package:common/src/features/env/domain/env.dart';
import 'package:common/src/platform/account/account.dart' hide AccountId;
import 'package:common/src/platform/account/api.dart';
import 'package:common/src/platform/app/launch_context.dart';
import 'package:common/src/platform/device/api.dart';
import 'package:common/src/platform/device/device.dart';
import 'package:common/src/platform/stage/stage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/annotations.dart';
import 'package:mockito/mockito.dart';

import '../../tools.dart';
import 'pause_origin.dart';
@GenerateNiceMocks([
  MockSpec<DeviceApi>(),
  MockSpec<StageStore>(),
  MockSpec<AccountStore>(),
  MockSpec<Persistence>(),
])
import 'device_test.mocks.dart';

final _fixtureJsonDevice = JsonDevice(
  deviceTag: "some-tag",
  lists: ["a", "b"],
  retention: "24h",
  paused: true,
  pausedForSeconds: 60,
  safeSearch: false,
);

class _FakeEnvActor extends EnvActor {
  _FakeEnvActor(this._deviceName);

  final String _deviceName;

  @override
  String get deviceName => _deviceName;
}

void main() {
  group("store", () {
    test("willUpdateObservablesOnFetch", () async {
      await withTrace((m) async {
        Core.register<StageStore>(MockStageStore());
        Core.register<AccountStore>(MockAccountStore());
        Core.register<EnvActor>(_FakeEnvActor('Example iPhone'));
        registerMemoryPauseOrigin();

        final api = MockDeviceApi();
        when(api.getDevice(any))
            .thenAnswer((_) => Future.value(_fixtureJsonDevice));
        Core.register<DeviceApi>(api);

        final subject = DeviceStore();
        mockAct(subject);

        subject.deviceTag = "some-tag";
        await subject.fetch(m);

        expect(subject.lists, ["a", "b"]);
        expect(subject.retention, "24h");
        expect(subject.cloudEnabled, false);
        expect(subject.safeSearch, false);
      });
    });

    test("willFetchOnCallsToActions", () async {
      await withTrace((m) async {
        Core.register<StageStore>(MockStageStore());
        Core.register<AccountStore>(MockAccountStore());
        Core.register<EnvActor>(_FakeEnvActor('Example iPhone'));
        registerMemoryPauseOrigin();

        final api = MockDeviceApi();
        when(api.getDevice(any))
            .thenAnswer((_) => Future.value(_fixtureJsonDevice));
        Core.register<DeviceApi>(api);

        final subject = DeviceStore();
        subject.deviceTag = "some-tag";
        mockAct(subject);

        await subject.setCloudEnabled(m, true);
        verify(api.putDevice(m, paused: false)).called(1);

        await subject.setRetention("1h", m);
        verify(api.putDevice(m, retention: "1h")).called(1);

        await subject.setLists(["c", "d"], m);
        verify(api.putDevice(m, lists: ["c", "d"])).called(1);

        await subject.setLists(["c", "d"], m, safeSearch: true);
        verify(api.putDevice(m, lists: ["c", "d"], safeSearch: true))
            .called(1);
      });
    });

    test("willSkipSetListsWhenListsAndSafeSearchUnchanged", () async {
      await withTrace((m) async {
        Core.register<StageStore>(MockStageStore());
        Core.register<AccountStore>(MockAccountStore());
        Core.register<EnvActor>(_FakeEnvActor('Example iPhone'));
        registerMemoryPauseOrigin();

        final api = MockDeviceApi();
        when(api.getDevice(any))
            .thenAnswer((_) => Future.value(_fixtureJsonDevice));
        Core.register<DeviceApi>(api);

        final subject = DeviceStore();
        mockAct(subject);
        await subject.fetch(m, force: true);

        expect(await subject.setLists(["b", "a"], m, safeSearch: false),
            isFalse);
        expect(await subject.setLists(["a", "b"], m), isFalse);
        verifyNever(api.putDevice(any,
            lists: anyNamed("lists"), safeSearch: anyNamed("safeSearch")));

        // Only the flag changed: still one save with both.
        expect(await subject.setLists(["a", "b"], m, safeSearch: true),
            isTrue);
        verify(api.putDevice(m, lists: ["a", "b"], safeSearch: true))
            .called(1);
      });
    });
  });

  group("account switch", () {
    Future<(DeviceStore, MockDeviceApi, MockAccountStore)> boot() async {
      Core.register<StageStore>(MockStageStore());
      final account = MockAccountStore();
      Core.register<AccountStore>(account);
      Core.register<EnvActor>(_FakeEnvActor('Example iPhone'));
      Core.register<BootstrapIdentityValue>(BootstrapIdentityValue()
        ..load = ((_) async => null)
        ..save = ((_, _) async {}));
      registerMemoryPauseOrigin();
      final api = MockDeviceApi();
      when(api.getDevice(any)).thenAnswer((_) async => _fixtureJsonDevice);
      Core.register<DeviceApi>(api);
      final subject = DeviceStore();
      mockAct(subject);
      return (subject, api, account);
    }

    test("aFailedFetchDoesNotKeepThePreviousAccountsLists", () async {
      await withTrace((m) async {
        final (subject, api, _) = await boot();
        await subject.fetch(m);
        expect(subject.lists, isNotNull);

        when(api.getDevice(any)).thenThrow(Exception("offline"));
        await expectLater(subject.onAccountIdChanged(m), throwsException);

        expect(subject.lists, isNull);
        expect(subject.safeSearch, isNull);
      });
    });

    // Both events of a switch, wired in the order the app registers them. Lists
    // the first fetch got are kept, so it has to ask for the new account.
    test("theFirstFetchAsksForTheNewAccount", () async {
      await withTrace((m) async {
        final (_, api, _) = await boot();
        final persistence = MockPersistence();
        Core.register<Persistence>(persistence, tag: Persistence.secure);
        final accountId = AccountId();
        Core.register<AccountId>(accountId);
        Core.register<AccountEphemeral>(AccountEphemeral());
        await Core.di.unregister<AccountStore>(instanceName: "default");
        final account = AccountStore();
        Core.register<AccountStore>(account);
        AccountActor().create(m);
        DeviceStore();
        final asked = <String?>[];
        when(api.getDevice(any)).thenAnswer((_) async {
          asked.add(accountId.present);
          return _fixtureJsonDevice;
        });
        JsonAccount json(String id) =>
            JsonAccount(id: id, activeUntil: null, active: true, type: "cloud");

        await account.propose(json("testaccount01"), m);
        asked.clear();
        await account.propose(json("testaccount02"), m);

        expect(asked, ["testaccount02", "testaccount02"]);
      });
    });

    test("aFetchStartedForThePreviousAccountIsDropped", () async {
      await withTrace((m) async {
        final (subject, api, _) = await boot();
        final held = Completer<JsonDevice>();
        when(api.getDevice(any)).thenAnswer((_) => held.future);
        final old = subject.fetch(m, force: true);

        when(api.getDevice(any)).thenThrow(Exception("offline"));
        await expectLater(subject.onAccountIdChanged(m), throwsException);
        held.complete(_fixtureJsonDevice);
        await old;

        expect(subject.lists, isNull);
        expect(subject.deviceTag, isNull);
      });
    });

    // A fetch also waits for storage after the response arrived. A switch in
    // that time must not let the old account's response through.
    test("aSwitchWhileThePauseOriginIsStoredDropsTheResponse", () async {
      await withTrace((m) async {
        final (subject, api, _) = await boot();
        final held = Completer<void>();
        final stored = <bool?>[];
        Core.get<PauseIssuedHereValue>().save = (_, value) async {
          stored.add(value);
          if (stored.length == 1) await held.future;
        };
        when(api.getDevice(any)).thenAnswer((_) async => JsonDevice(
              deviceTag: "some-tag",
              lists: ["a", "b"],
              retention: "24h",
              paused: false,
              pausedForSeconds: 0,
              safeSearch: false,
            ));
        final old = subject.fetch(m, force: true);
        await pumpEventQueue();
        expect(stored, [false], reason: "the fetch has to be waiting for storage");

        when(api.getDevice(any)).thenThrow(Exception("offline"));
        await expectLater(subject.onAccountIdChanged(m), throwsException);
        held.complete();
        await old;

        expect(subject.lists, isNull);
        expect(subject.deviceTag, isNull);
      });
    });

    test("aSwitchWhileTheIdentityIsStoredEndsTheFetch", () async {
      await withTrace((m) async {
        final (subject, api, account) = await boot();
        when(account.account).thenReturn(AccountState("testaccount01",
            JsonAccount(id: "testaccount01", activeUntil: null, active: true, type: "cloud")));
        final held = Completer<void>();
        var saves = 0;
        Core.get<BootstrapIdentityValue>().save = (_, _) async {
          if (++saves == 1) await held.future;
        };
        var changes = 0;
        subject.addOn(deviceChanged, (_) => changes++);
        final old = subject.fetch(m, force: true);
        await pumpEventQueue();
        expect(saves, 1, reason: "the fetch has to be waiting for storage");

        when(account.account).thenReturn(AccountState("testaccount02",
            JsonAccount(id: "testaccount02", activeUntil: null, active: true, type: "cloud")));
        when(api.getDevice(any)).thenThrow(Exception("offline"));
        await expectLater(subject.onAccountIdChanged(m), throwsException);
        held.complete();
        await old;

        expect(subject.lists, isNull);
        expect(changes, 0, reason: "the old device was announced after the switch");
      });
    });

    test("anUpgradeDuringAFetchDropsTheSampleDevice", () async {
      await withTrace((m) async {
        final (subject, api, account) = await boot();
        AccountState state(String type) => AccountState(
            "testaccount01",
            JsonAccount(id: "testaccount01", activeUntil: null, active: type != "libre", type: type));
        when(account.account).thenReturn(state("libre"));
        when(account.isFreemium).thenReturn(true);
        final held = Completer<JsonDevice>();
        when(api.getDevice(any)).thenAnswer((_) => held.future);
        final sample = subject.onAccountChanged(m);

        when(account.account).thenReturn(state("cloud"));
        when(account.isFreemium).thenReturn(false);
        when(api.getDevice(any)).thenThrow(Exception("offline"));
        await expectLater(subject.onAccountChanged(m), throwsException);
        held.complete(_fixtureJsonDevice);
        await sample;

        expect(subject.lists, isNull);
      });
    });

    test("anUpgradeFromFreemiumReplacesTheSampleDevice", () async {
      await withTrace((m) async {
        final (subject, api, account) = await boot();
        AccountState state(String type) => AccountState(
            "testaccount01",
            JsonAccount(id: "testaccount01", activeUntil: null, active: type != "libre", type: type));
        when(account.account).thenReturn(state("libre"));
        when(account.isFreemium).thenReturn(true);
        await subject.fetch(m);

        when(account.account).thenReturn(state("cloud"));
        when(account.isFreemium).thenReturn(false);
        when(api.getDevice(any)).thenThrow(Exception("offline"));
        await expectLater(subject.onAccountChanged(m), throwsException);
        expect(subject.lists, isNull, reason: "sample lists are not the account's");

        when(api.getDevice(any)).thenAnswer((_) async => _fixtureJsonDevice);
        // Not held back by the cache of the sample.
        await subject.fetch(m);
        expect(subject.lists, ["a", "b"]);

        // An ordinary account change still does not refetch.
        clearInteractions(api);
        await subject.onAccountChanged(m);
        verifyNever(api.getDevice(any));
      });
    });
  });

  group("family", () {
    test("anAccountSwitchForgetsNothing", () async {
      await withTrace((m) async {
        Core.register<StageStore>(MockStageStore());
        final account = MockAccountStore();
        Core.register<AccountStore>(account);
        Core.register<EnvActor>(_FakeEnvActor('Example iPhone'));
        Core.register<BootstrapIdentityValue>(BootstrapIdentityValue()
          ..load = ((_) async => null)
          ..save = ((_, _) async {}));
        registerMemoryPauseOrigin();
        final api = MockDeviceApi();
        Core.register<DeviceApi>(api);
        Core.act = ActScreenplay(ActScenario.test, Flavor.family, PlatformType.iOS);
        final subject = DeviceStore()..lists = ["a", "b"];
        for (final id in ["testaccount01", "testaccount02"]) {
          when(account.account).thenReturn(AccountState(
              id, JsonAccount(id: id, activeUntil: null, active: true, type: "family")));
          await subject.onAccountChanged(m);
        }
        await subject.onAccountIdChanged(m);

        expect(subject.lists, ["a", "b"]);
        verifyNever(api.getDevice(any));
      });
    });
  });

  // TODO: verify bad json input from api

  group("storeErrors", () {
    test("willNotUpdateObservablesOnFetchError", () async {
      await withTrace((m) async {
        Core.register<StageStore>(MockStageStore());
        Core.register<AccountStore>(MockAccountStore());
        Core.register<EnvActor>(_FakeEnvActor('Example iPhone'));
        registerMemoryPauseOrigin();

        final api = MockDeviceApi();
        when(api.getDevice(any)).thenThrow(Exception("test"));
        Core.register<DeviceApi>(api);

        final subject = DeviceStore();

        await expectLater(subject.fetch(m), throwsException);

        expect(subject.deviceTag, null);
        expect(subject.lists, null);
        expect(subject.retention, null);
        expect(subject.cloudEnabled, null);
      });
    });

    test("willPropagateFetchErrorOnCallsToActions", () async {
      await withTrace((m) async {
        Core.register<StageStore>(MockStageStore());
        Core.register<AccountStore>(MockAccountStore());
        Core.register<EnvActor>(_FakeEnvActor('Example iPhone'));
        registerMemoryPauseOrigin();

        final api = MockDeviceApi();
        when(api.getDevice(any)).thenThrow(Exception("test"));
        Core.register<DeviceApi>(api);

        final subject = DeviceStore();

        await expectLater(subject.setCloudEnabled(m, true), throwsException);
        await expectLater(subject.setRetention("1h", m), throwsException);
      });
    });

    test("setListsSucceedsWhenOnlyRefreshFails", () async {
      await withTrace((m) async {
        Core.register<StageStore>(MockStageStore());
        Core.register<AccountStore>(MockAccountStore());
        Core.register<EnvActor>(_FakeEnvActor('Example iPhone'));
        registerMemoryPauseOrigin();

        final api = MockDeviceApi();
        when(api.getDevice(any)).thenThrow(Exception("test"));
        Core.register<DeviceApi>(api);

        final subject = DeviceStore();

        // The PUT went through, so the save counts even though the refresh failed.
        expect(await subject.setLists(["c", "d"], m), isTrue);
        verify(api.putDevice(m, lists: ["c", "d"])).called(1);
        expect(subject.lists, ["c", "d"]);
      });
    });
  });
}
