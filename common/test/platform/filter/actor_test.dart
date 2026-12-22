import 'dart:async';

import 'package:common/src/core/core.dart';
import 'package:common/src/features/account/domain/account.dart';
import 'package:common/src/features/api/domain/api.dart';
import 'package:common/src/features/env/domain/env.dart';
import 'package:common/src/features/filter/domain/filter.dart';
import 'package:common/src/features/list/domain/list.dart';
import 'package:common/src/features/toast/domain/toast.dart';
import 'package:common/src/platform/account/account.dart';
import 'package:common/src/platform/account/api.dart';
import 'package:common/src/platform/app/launch_context.dart';
import 'package:common/src/platform/device/api.dart';
import 'package:common/src/platform/device/device.dart';
import 'package:common/src/platform/filter/filter.dart';
import 'package:common/src/platform/stage/stage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/annotations.dart';
import 'package:mockito/mockito.dart';

import '../../tools.dart';
import '../device/pause_origin.dart';
@GenerateNiceMocks([
  MockSpec<StageStore>(),
  MockSpec<AccountStore>(),
])
import 'actor_test.mocks.dart';

const _small = "id-oisd-small";
const _big = "id-oisd-big";
const _nsfw = "id-oisd-nsfw";

/// Stands in for the v2 device endpoint: PUT stores the lists and the safe
/// search flag, GET returns them. [fail] makes every PUT reject like a failed
/// request, [failNext] only that many, [failGet] the GET, and [gate] holds
/// the next PUT until completed.
class _FakeDeviceApi extends DeviceApi {
  bool fail = false;
  int failNext = 0;
  bool failGet = false;
  int gets = 0;
  Completer<void>? gate;
  List<String> stored = [_small];
  bool storedSafeSearch = false;
  final List<List<String>> puts = [];
  // The safe_search sent with each PUT in [puts], null when left out.
  final List<bool?> safeSearchPuts = [];

  @override
  Future<JsonDevice> getDevice(Marker m) async {
    gets++;
    if (failGet) throw Exception("network down");
    return JsonDevice(
        deviceTag: "example-tag",
        lists: stored.toList(),
        retention: "",
        paused: false,
        pausedForSeconds: 0,
        safeSearch: storedSafeSearch);
  }

  @override
  Future<void> putDevice(Marker m,
      {bool? paused,
      int? pausedForSeconds,
      List<String>? lists,
      String? retention,
      bool? safeSearch}) async {
    puts.add(lists!);
    safeSearchPuts.add(safeSearch);
    // Decided when the PUT starts, so a later PUT can finish first.
    final failThis = failNext > 0;
    if (failThis) failNext--;
    final held = gate;
    gate = null;
    await held?.future;
    if (failThis) throw Exception("network down");
    if (fail) throw Exception("network down");
    stored = lists.toList();
    if (safeSearch != null) storedSafeSearch = safeSearch;
  }
}

// Lists beyond OISD, for the v6 main list and extras.
const _unified = "id-stevenblack-unified";
const _adult = "id-stevenblack-adult";
const _adaway = "id-adaway-standard";
const _noSafeSearch = "id-safesearch-nosafesearch";

const _securityLists = [
  ("id-phishingarmy-standard", "phishingarmy", "standard"),
  ("id-urlhaus-standard", "urlhaus", "standard"),
  ("id-spam404-standard", "spam404", "standard"),
  ("id-blocklist-malware", "blocklist", "malware"),
  ("id-blocklist-phishing", "blocklist", "phishing"),
];

class _FakeListApi extends ListApi {
  /// Also lists Steven Black and AdAway, which the older tests rely on
  /// being missing from the catalog.
  final bool wide;

  /// Also lists the security lists, which the v6 defaults leave off.
  final bool security;

  /// Answers with the sample a freemium account gets instead of the catalog.
  bool sample = false;
  bool fail = false;
  int gets = 0;

  /// Holds the next answer until completed.
  Completer<void>? gate;

  _FakeListApi({this.wide = false, this.security = false});

  @override
  Future<List<JsonListItem>> get(Marker m) async {
    gets++;
    final held = gate;
    gate = null;
    await held?.future;
    if (fail) throw Exception("network down");
    if (sample) {
      return ListMarshal().lists(FreemiumDataProvider().getDataFor(ApiEndpoint.getLists, null));
    }
    return _catalog();
  }

  List<JsonListItem> _catalog() => [
        _list(_small, "oisd", "small"),
        _list(_big, "oisd", "big"),
        _list(_nsfw, "oisd", "nsfw"),
        if (wide) ...[
          _list(_unified, "stevenblack", "unified"),
          _list(_adult, "stevenblack", "adult"),
          _list(_adaway, "adaway", "standard"),
          _list(_noSafeSearch, "safesearch", "nosafesearch"),
        ],
        if (security)
          for (final (id, vendor, variant) in _securityLists) _list(id, vendor, variant),
      ];

  JsonListItem _list(String id, String vendor, String variant) => JsonListItem(
        id: id,
        path: "mirror/v5/$vendor/$variant/hosts.txt",
        vendor: vendor,
        variant: variant,
        managed: true,
        allowlist: false,
      );
}

class _FakeEnvActor extends EnvActor {
  @override
  String get deviceName => "Example iPhone";
}

class _FakeAccountActor extends AccountActor {
  @override
  Future<void> onStart(Marker m) async {}
}

class _RecordingToast extends ToastActor {
  final List<String> shown = [];
  final List<String> errors = [];

  @override
  void show(String text) => shown.add(text);

  @override
  void showError(String text) => errors.add(text);
}

class _Subject {
  final PlatformFilterActor actor;
  final _FakeDeviceApi api;
  final _RecordingToast toast;

  _Subject(this.actor, this.api, this.toast);

  CurrentConfig get config => Core.get<CurrentConfig>();

  Future<List<String>> oisd() async {
    final selected = await Core.get<SelectedFilters>().now();
    return selected.firstWhere((it) => it.filterName == "oisd").options;
  }

  /// The main list as the v6 screen shows it.
  Future<BlocklistKey?> main(Marker m) async {
    final pick = await Core.get<BlocklistMainPick>().fetch(m);
    return v6MainBlocklist(await Core.get<SelectedFilters>().now(),
        pick: BlocklistKey.fromTag(pick));
  }

  /// The lists that are on besides the main one.
  Future<Set<BlocklistKey>> extras(Marker m) async {
    final main = await this.main(m);
    return selectedBlocklists(await Core.get<SelectedFilters>().now())
      ..remove(main);
  }
}

/// Wires the real filter, device and legacy filter actors over fake
/// endpoints, and waits until the device's lists show as selected.
/// [beforeStart] replaces the first device fetch with what the app did before
/// the legacy filter actor started.
Future<_Subject> _boot(Marker m,
    {List<String>? stored,
    bool safeSearch = false,
    bool wide = false,
    bool security = false,
    AccountStore? account,
    _FakeListApi? lists,
    Future<void> Function(DeviceStore device, _FakeDeviceApi api)? beforeStart}) async {
  Core.register<StageStore>(MockStageStore());
  Core.register<AccountStore>(account ?? MockAccountStore());
  Core.register<EnvActor>(_FakeEnvActor());
  Core.register<BootstrapIdentityValue>(BootstrapIdentityValue()
    ..load = ((_) async => null)
    ..save = ((_, _) async {}));
  registerMemoryPauseOrigin();
  Core.register<AccountActor>(_FakeAccountActor());
  final toast = _RecordingToast();
  Core.register<ToastActor>(toast);

  final api = _FakeDeviceApi();
  if (stored != null) api.stored = stored;
  api.storedSafeSearch = safeSearch;
  Core.register<DeviceApi>(api);
  final device = DeviceStore();
  Core.register<DeviceStore>(device);

  Core.register<ListApi>(lists ?? _FakeListApi(wide: wide, security: security));
  Core.register<Persistence>(Persistence(isSecure: false));
  Core.register<BlocklistMainPick>(BlocklistMainPick());
  Core.register<KnownFilters>(KnownFilters(isFamily: false));
  Core.register<DefaultFilters>(DefaultFilters(false));
  Core.register<CurrentConfig>(CurrentConfig());
  Core.register<SelectedFilters>(SelectedFilters());
  // A reload the config change starts has no caller to catch a failed catalog
  // request, so it ends in the zone. Any other error still fails the test.
  final zone = Zone.current;
  Core.register<FilterActor>(runZonedGuarded(FilterActor.new, (e, s) {
    if (!"$e".contains("network down")) zone.handleUncaughtError(e, s);
  })!);

  final actor = PlatformFilterActor(debounce: const Duration(milliseconds: 300));
  Core.register<PlatformFilterActor>(actor);
  await beforeStart?.call(device, api);
  await actor.onStart(m);

  if (beforeStart == null) await device.fetch(m, force: true);
  await _settle();
  return _Subject(actor, api, toast);
}

/// Lets the debounced save and the refresh it triggers finish.
Future<void> _settle() async {
  await Future.delayed(const Duration(milliseconds: 600));
  await pumpEventQueue();
}

/// The time between two quick taps, shorter than the debounce. Back to back
/// toggles with no gap race the filter reload, which a person can't do.
Future<void> _tapGap() => Future.delayed(const Duration(milliseconds: 50));

AccountState _account(String id, String type) => AccountState(
    id, JsonAccount(id: id, activeUntil: null, active: type != "libre", type: type));

void main() {
  group("toggleFilterOption", () {
    test("successfulSaveShowsNoToast", () async {
      await withTrace((m) async {
        final s = await _boot(m);
        expect(await s.oisd(), ["small"]);

        await s.actor.toggleFilterOption("oisd", "big", m);
        await _settle();

        expect(s.api.puts, [
          [_small, _big]
        ]);
        expect(await s.oisd(), ["small", "big"]);
        expect(s.toast.shown, isEmpty);
        expect(s.toast.errors, isEmpty);
      });
    });

    test("failedSaveRevertsToPreviousSelection", () async {
      await withTrace((m) async {
        final s = await _boot(m);
        s.api.fail = true;

        await s.actor.toggleFilterOption("oisd", "big", m);
        await _settle();

        expect(s.api.puts, hasLength(1));
        expect(await s.oisd(), ["small"]);
      });
    });

    test("failedSaveShowsErrorNotConfirmation", () async {
      await withTrace((m) async {
        final s = await _boot(m);
        s.api.fail = true;

        await s.actor.toggleFilterOption("oisd", "big", m);
        await _settle();

        expect(s.toast.errors, ["toast save failed".i18n]);
        expect(s.toast.shown, isEmpty);
      });
    });

    test("rapidTogglesSaveOnce", () async {
      await withTrace((m) async {
        final s = await _boot(m);

        await s.actor.toggleFilterOption("oisd", "big", m);
        await _tapGap();
        await s.actor.toggleFilterOption("oisd", "nsfw", m);
        await _settle();

        expect(s.api.puts, hasLength(1));
        expect(s.api.puts.single.toSet(), {_small, _big, _nsfw});
        expect(s.toast.shown, isEmpty);
        expect(s.toast.errors, isEmpty);
      });
    });

    test("toggleUndoneBeforeSaveSendsNothing", () async {
      await withTrace((m) async {
        final s = await _boot(m);

        await s.actor.toggleFilterOption("oisd", "big", m);
        await _tapGap();
        await s.actor.toggleFilterOption("oisd", "big", m);
        await _settle();

        expect(s.api.puts, isEmpty);
        expect(s.toast.shown, isEmpty);
        expect(s.toast.errors, isEmpty);
      });
    });

    test("failureBeforeSaveRestoresPreviousSelection", () async {
      await withTrace((m) async {
        final s = await _boot(m);

        // An option the filter does not know makes building the config throw.
        await s.actor.toggleFilterOption("oisd", "unknown", m);
        await _settle();

        expect(await s.oisd(), ["small"]);
        expect(s.api.puts, isEmpty);
        expect(s.toast.errors, ["toast save failed".i18n]);
        expect(s.toast.shown, isEmpty);
      });
    });
    test("refreshFailureAfterSaveShowsNoError", () async {
      await withTrace((m) async {
        final s = await _boot(m);
        s.api.failGet = true;

        await s.actor.toggleFilterOption("oisd", "big", m);
        await _settle();

        expect(s.api.stored, [_small, _big]);
        expect(await s.oisd(), ["small", "big"]);
        expect(s.toast.shown, isEmpty);
        expect(s.toast.errors, isEmpty);
      });
    });

    test("toggleDuringFailedSaveIsKept", () async {
      await withTrace((m) async {
        final s = await _boot(m);
        s.api.failNext = 1;
        final held = s.api.gate = Completer();

        await s.actor.toggleFilterOption("oisd", "big", m);
        await _settle(); // The first save is now waiting on the server.
        await s.actor.toggleFilterOption("oisd", "nsfw", m);
        held.complete();
        await _settle();

        expect(s.api.puts, hasLength(2));
        expect(s.api.stored.toSet(), {_small, _big, _nsfw});
        expect(await s.oisd(), ["small", "big", "nsfw"]);
        expect(s.toast.errors, ["toast save failed".i18n]);
        expect(s.toast.shown, isEmpty);
      });
    });

    test("failedRollbackIsHandled", () async {
      await withTrace((m) async {
        final s = await _boot(m);
        s.api.fail = true;

        await s.actor.toggleFilterOption("oisd", "big", m);
        s.config.save = (m, _) async => throw Exception("storage down");
        await _settle();

        expect(s.toast.errors, ["toast save failed".i18n]);
        expect(s.toast.shown, isEmpty);
      });
    });

    test("failedConfigChangeLeavesLaterSavesSilent", () async {
      await withTrace((m) async {
        final s = await _boot(m);

        s.config.save = (m, _) async => throw Exception("storage down");
        await s.actor.toggleFilterOption("oisd", "big", m);
        s.config.save = null;
        await _settle();
        expect(s.toast.errors, ["toast save failed".i18n]);

        // A save nobody asked for, like the defaults.
        await s.config.change(m, UserFilterConfig({_small, _nsfw}, {}));
        await _settle();

        expect(s.api.puts, hasLength(1));
        expect(s.toast.shown, isEmpty);
      });
    });

    test("unchangedConfigLeavesLaterSavesSilent", () async {
      await withTrace((m) async {
        final s = await _boot(m);

        // Not in the list catalog, so the config stays the same.
        await s.actor.toggleFilterOption("stevenblack", "unified", m);
        await _settle();
        expect(s.api.puts, isEmpty);

        // A save nobody asked for, like the defaults.
        await s.config.change(m, UserFilterConfig({_small, _nsfw}, {}));
        await _settle();

        expect(s.api.puts, hasLength(1));
        expect(s.toast.shown, isEmpty);
        expect(s.toast.errors, isEmpty);
      });
    });
  });

  // The catalog is fetched as a sample while the account is freemium. Mapping a
  // paid device's lists with it finds none, which used to put the defaults on.
  group("upgrade from freemium", () {
    const saved = [_small, _adaway, "id-urlhaus-standard"];

    /// A freemium account that settled on the sample catalog, then paid. The
    /// server still has the lists saved earlier.
    Future<_Subject> upgrade(Marker m, {bool failLists = false}) async {
      final account = MockAccountStore();
      when(account.isFreemium).thenReturn(true);
      final lists = _FakeListApi(wide: true, security: true)..sample = true;
      final s = await _boot(m, account: account, lists: lists);
      // Settles the cache: a refresh of the same device changes no config.
      await Core.get<FilterActor>().reload(m);
      await _settle();
      expect(s.api.puts, isEmpty);

      when(account.isFreemium).thenReturn(false);
      lists.sample = false;
      lists.fail = failLists;
      s.api.stored = saved.toList();
      return s;
    }

    void expectSavedListsKept(_Subject s) {
      expect(s.api.puts, isEmpty);
      expect(s.api.stored, saved);
      expect(s.config.present?.lists, saved.toSet());
    }

    test("aDeviceRefreshKeepsTheSavedLists", () async {
      await withTrace((m) async {
        final s = await upgrade(m);
        await Core.get<DeviceStore>().fetch(m, force: true);
        await _settle();
        expectSavedListsKept(s);
      });
    });

    test("aSecondRefreshKeepsThemToo", () async {
      await withTrace((m) async {
        final s = await upgrade(m);
        await Core.get<DeviceStore>().fetch(m, force: true);
        await _settle();
        await Core.get<DeviceStore>().fetch(m, force: true);
        await Core.get<FilterActor>().reload(m);
        await _settle();
        expectSavedListsKept(s);
      });
    });

    test("aFailedCatalogFetchSavesNothing", () async {
      await withTrace((m) async {
        final s = await upgrade(m, failLists: true);
        await expectLater(Core.get<FilterActor>().reload(m), throwsException);
        expect(s.api.puts, isEmpty);
      });
    });

    test("theRealCatalogIsFetchedOnce", () async {
      await withTrace((m) async {
        final lists = _FakeListApi(wide: true, security: true);
        await _boot(m, stored: saved.toList(), lists: lists);
        final before = lists.gets;
        await Core.get<FilterActor>().reload(m);
        await Core.get<FilterActor>().reload(m);
        await _settle();
        expect(lists.gets, before);
      });
    });
  });

  // Until the account's own lists are mapped, the selection must stay empty and
  // nothing may be saved: it would replace lists the user never saw.
  group("unknown server state", () {
    const saved = [_small, _adaway, "id-urlhaus-standard"];
    const adaway = BlocklistKey("adaway", "standard");
    const phishing = BlocklistKey("phishingarmy", "standard");
    const spam = BlocklistKey("spam404", "standard");
    const unified = BlocklistKey("stevenblack", "unified");

    late MockAccountStore account;
    late _FakeListApi lists;

    void become(String id, String type, {bool freemium = false}) {
      when(account.account).thenReturn(_account(id, type));
      when(account.isFreemium).thenReturn(freemium);
    }

    /// Settled as freemium on the sample, with the v6 defaults selected.
    Future<_Subject> bootFreemium(Marker m) async {
      account = MockAccountStore();
      become("testaccount01", "libre", freemium: true);
      lists = _FakeListApi(wide: true, security: true)..sample = true;
      final s = await _boot(m, account: account, lists: lists);
      await Core.get<FilterActor>().reload(m);
      await _settle();
      expect(selectedBlocklists(await Core.get<SelectedFilters>().now()), isNotEmpty);
      return s;
    }

    void pay(_Subject s) {
      become("testaccount01", "cloud");
      lists.sample = false;
      s.api.stored = saved.toList();
    }

    /// Settled as a paid account with [stored] lists.
    Future<_Subject> bootPaid(Marker m, List<String> stored) async {
      account = MockAccountStore();
      become("testaccount01", "cloud");
      lists = _FakeListApi(wide: true, security: true);
      return await _boot(m, account: account, lists: lists, stored: stored);
    }

    Future<void> expectRefused(_Subject s, Marker m) async {
      final puts = s.api.puts.length;
      expect(selectedBlocklists(await Core.get<SelectedFilters>().now()), isEmpty,
          reason: "the screen blocks taps only while nothing is selected");
      await s.actor.toggleExtraBlocklist(adaway, true, m);
      await s.actor.selectMainBlocklist(unified, m);
      await s.actor.toggleFilterOption("adaway", "standard", m);
      await s.actor.enableFilter("adaway", m);
      await s.actor.disableFilter("adaway", m);
      await _settle();
      expect(s.api.puts, hasLength(puts));
      expect(selectedBlocklists(await Core.get<SelectedFilters>().now()), isEmpty);
    }

    /// Once the account's lists are read, a toggle adds to them.
    Future<void> expectNextToggleKeeps(_Subject s, List<String> stored, Marker m) async {
      final puts = s.api.puts.length;
      await Core.get<DeviceStore>().fetch(m, force: true);
      await _settle();
      expect(s.api.puts, hasLength(puts));
      await s.actor.toggleExtraBlocklist(phishing, true, m);
      await _settle();
      expect(s.api.puts, hasLength(puts + 1));
      expect(s.api.puts.last.toSet(), {...stored, "id-phishingarmy-standard"});
    }

    test("upgradeWithFailedCatalogKeepsTheSavedLists", () async {
      await withTrace((m) async {
        final s = await bootFreemium(m);
        pay(s);
        lists.fail = true;
        await Core.get<DeviceStore>().fetch(m, force: true);
        await _settle();
        lists.fail = false; // Back online, nothing refreshed yet.

        await expectRefused(s, m);
        await expectNextToggleKeeps(s, saved, m);
      });
    });

    test("upgradeWithFailedDeviceFetchKeepsTheSavedLists", () async {
      await withTrace((m) async {
        final s = await bootFreemium(m);
        pay(s);
        s.api.failGet = true;
        await expectLater(Core.get<DeviceStore>().onAccountChanged(m), throwsException);
        await _settle();
        s.api.failGet = false;

        await expectRefused(s, m);
        await expectNextToggleKeeps(s, saved, m);
      });
    });

    test("accountSwitchWithFailedFetchDropsThePreviousSelection", () async {
      await withTrace((m) async {
        final s = await bootPaid(m, [_big, _adaway]);
        become("testaccount02", "cloud");
        s.api.stored = saved.toList();
        s.api.failGet = true;
        // Both events, as AccountStore sends them.
        await expectLater(Core.get<DeviceStore>().onAccountChanged(m), throwsException);
        await expectRefused(s, m);
        await expectLater(Core.get<DeviceStore>().onAccountIdChanged(m), throwsException);
        await _settle();
        s.api.failGet = false;

        await expectRefused(s, m);
        await expectNextToggleKeeps(s, saved, m);
      });
    });

    // Going back to Home refreshes unforced, which the cache may skip.
    test("aFailedCatalogIsRetriedOnTheNextRefresh", () async {
      await withTrace((m) async {
        final s = await bootFreemium(m);
        pay(s);
        lists.fail = true;
        await Core.get<DeviceStore>().onAccountChanged(m);
        await _settle();
        expect(selectedBlocklists(await Core.get<SelectedFilters>().now()), isEmpty);

        // Still failing: one try per refresh, and none in between.
        var tries = lists.gets;
        var gets = s.api.gets;
        await Core.get<DeviceStore>().fetch(m).catchError((_) {});
        await _settle();
        expect(lists.gets, tries + 1);
        expect(s.api.gets, gets + 1);

        lists.fail = false;
        await Core.get<DeviceStore>().fetch(m);
        await _settle();
        expect(s.config.present?.lists, saved.toSet());
        expect(await s.oisd(), ["small"]);

        // Mapped: the cache holds again.
        tries = lists.gets;
        gets = s.api.gets;
        await Core.get<DeviceStore>().fetch(m);
        await _settle();
        expect(lists.gets, tries);
        expect(s.api.gets, gets);
        expect(s.api.puts, isEmpty);
      });
    });

    test("aRefreshWhileTheCatalogLoadsIsStillCached", () async {
      await withTrace((m) async {
        final s = await bootFreemium(m);
        pay(s);
        final held = lists.gate = Completer<void>();
        await Core.get<DeviceStore>().onAccountChanged(m);
        await pumpEventQueue();
        final gets = s.api.gets;
        await Core.get<DeviceStore>().fetch(m);
        expect(s.api.gets, gets);
        held.complete();
        await _settle();
        expect(s.config.present?.lists, saved.toSet());
      });
    });

    // Nothing saved is not the same as not known: the defaults still apply.
    for (final failsFirst in [false, true]) {
      test("anUpgradeWithNoSavedListsSavesTheDefaultsOnce(failsFirst: $failsFirst)", () async {
        await withTrace((m) async {
          final s = await bootFreemium(m);
          pay(s);
          s.api.stored = [];
          lists.fail = failsFirst;
          await Core.get<DeviceStore>().onAccountChanged(m);
          await _settle();
          if (failsFirst) {
            expect(s.api.puts, isEmpty);
            lists.fail = false;
            await Core.get<DeviceStore>().fetch(m);
            await _settle();
          }
          await Core.get<DeviceStore>().fetch(m, force: true);
          await _settle();

          expect(s.api.puts, [
            [_small]
          ]);
          expect(await s.oisd(), ["small"]);
        });
      });
    }

    group("switch already fetched", () {
      /// AccountStore sends both events; here the first one got the lists.
      Future<_Subject> switched(Marker m) async {
        final s = await bootPaid(m, [_big, _adaway]);
        become("testaccount02", "cloud");
        s.api.stored = saved.toList();
        await Core.get<DeviceStore>().onAccountChanged(m);
        await pumpEventQueue();
        expect(s.config.present?.lists, saved.toSet());
        return s;
      }

      test("aFailedSecondFetchKeepsTheNewLists", () async {
        await withTrace((m) async {
          final s = await switched(m);
          s.api.failGet = true;
          await expectLater(Core.get<DeviceStore>().onAccountIdChanged(m), throwsException);
          await _settle();

          expect(Core.get<DeviceStore>().lists, saved);
          expect(await s.oisd(), ["small"]);
          expect(s.api.puts, isEmpty);
        });
      });

      test("aQuickToggleIsSaved", () async {
        await withTrace((m) async {
          final s = await switched(m);
          await s.actor.toggleExtraBlocklist(phishing, true, m);
          await Core.get<DeviceStore>().onAccountIdChanged(m);
          await _settle();

          expect(s.api.puts, hasLength(1));
          expect(s.api.puts.single.toSet(), {...saved, "id-phishingarmy-standard"});
        });
      });
    });

    test("aDebouncedSaveIsNotSentAfterASwitch", () async {
      await withTrace((m) async {
        final s = await bootPaid(m, [_big, _adaway]);
        await s.actor.toggleExtraBlocklist(spam, true, m);
        become("testaccount02", "cloud");
        s.api.stored = saved.toList();
        await Core.get<DeviceStore>().onAccountIdChanged(m);
        await _settle();

        expect(s.api.puts, isEmpty);
        await expectNextToggleKeeps(s, saved, m);
      });
    });

    test("aChangeInProgressIsDroppedOnASwitch", () async {
      await withTrace((m) async {
        final s = await bootPaid(m, [_big, _adaway]);
        // Held where a main change waits: storing the pick.
        final held = Completer<void>();
        Core.get<BlocklistMainPick>().save = (_, _) => held.future;
        final change = s.actor.selectMainBlocklist(unified, m);
        await pumpEventQueue();
        become("testaccount02", "cloud");
        s.api.stored = saved.toList();
        s.api.failGet = true;
        await expectLater(Core.get<DeviceStore>().onAccountIdChanged(m), throwsException);
        held.complete();
        await change;
        await _settle();
        s.api.failGet = false;

        expect(s.api.puts, isEmpty);
        await expectRefused(s, m);
        await expectNextToggleKeeps(s, saved, m);
      });
    });

    for (final fails in [true, false]) {
      test("aSaveInFlightDuringASwitchLeavesNothingBehind(fails: $fails)", () async {
        await withTrace((m) async {
          final s = await bootPaid(m, [_big, _adaway]);
          final held = s.api.gate = Completer();
          s.api.failNext = fails ? 1 : 0;
          await s.actor.toggleExtraBlocklist(spam, true, m);
          await _settle(); // Sent for the previous account, and waiting.
          expect(s.api.puts, hasLength(1));

          become("testaccount02", "cloud");
          s.api.failGet = true;
          await expectLater(Core.get<DeviceStore>().onAccountIdChanged(m), throwsException);
          held.complete();
          await _settle();
          s.api.failGet = false;
          s.api.stored = saved.toList();

          expect(Core.get<DeviceStore>().lists, isNull);
          expect(s.toast.errors, isEmpty);
          await expectRefused(s, m);
          await expectNextToggleKeeps(s, saved, m);
        });
      });
    }

    // The account refresh at app start runs before the actor starts, which then
    // gets the events it missed, the forget among them, all at once.
    group("forgotten before the actor started", () {
      Future<_Subject> boot(Marker m,
          Future<void> Function(DeviceStore device, _FakeDeviceApi api) beforeStart) async {
        account = MockAccountStore();
        lists = _FakeListApi(wide: true, security: true);
        return await _boot(m, account: account, lists: lists, beforeStart: beforeStart);
      }

      Future<void> expectMapped(_Subject s, Marker m) async {
        expect(s.api.puts, isEmpty);
        expect(s.config.present?.lists, saved.toSet());
        expect(await s.oisd(), ["small"]);
        await s.actor.toggleExtraBlocklist(phishing, true, m);
        await _settle();
        expect(s.api.puts, hasLength(1));
        expect(s.api.puts.single.toSet(), {...saved, "id-phishingarmy-standard"});
      }

      test("anUpgradeIsMapped", () async {
        await withTrace((m) async {
          final s = await boot(m, (device, api) async {
            become("testaccount01", "libre", freemium: true);
            await device.fetch(m, force: true);
            become("testaccount01", "cloud");
            api.stored = saved.toList();
            await device.onAccountChanged(m);
          });
          await expectMapped(s, m);
        });
      });

      test("aReplacedAccountIsMapped", () async {
        await withTrace((m) async {
          final s = await boot(m, (device, api) async {
            become("testaccount01", "cloud");
            api.stored = [_big];
            await device.fetch(m, force: true);
            become("testaccount02", "cloud");
            api.stored = saved.toList();
            await device.onAccountChanged(m);
            await device.onAccountIdChanged(m);
          });
          await expectMapped(s, m);
        });
      });

      test("aFailedFetchStaysLoadingAndRecovers", () async {
        await withTrace((m) async {
          final s = await boot(m, (device, api) async {
            become("testaccount01", "libre", freemium: true);
            await device.fetch(m, force: true);
            become("testaccount01", "cloud");
            api.stored = saved.toList();
            api.failGet = true;
            await expectLater(device.onAccountChanged(m), throwsException);
          });
          s.api.failGet = false;

          await expectRefused(s, m);
          await expectNextToggleKeeps(s, saved, m);
        });
      });
    });

    test("familySelectionIsLeftAlone", () async {
      await withTrace((m) async {
        final s = await bootPaid(m, [_big, _adaway]);
        final config = s.config.present;
        Core.act = ActScreenplay(ActScenario.test, Flavor.family, PlatformType.iOS);
        await Core.get<DeviceStore>().onAccountIdChanged(m);
        await pumpEventQueue();
        expect(s.config.present, config);
        expect(await s.oisd(), ["big"]);
      });
    });
  });

  group("v6 blocklists", () {
    const small = BlocklistKey("oisd", "small");
    const big = BlocklistKey("oisd", "big");
    const nsfw = BlocklistKey("oisd", "nsfw");
    const unified = BlocklistKey("stevenblack", "unified");
    const adult = BlocklistKey("stevenblack", "adult");
    const adaway = BlocklistKey("adaway", "standard");

    test("freshAccountGetsOisdSmallAsMain", () async {
      await withTrace((m) async {
        // The server has nothing yet, so the defaults go on at start.
        final s = await _boot(m, stored: [], wide: true);

        expect(await s.main(m), small);
        expect(await s.extras(m), isEmpty);
        expect(s.api.puts, [
          [_small]
        ]);
      });
    });

    test("loadingExistingSelectionSavesNothing", () async {
      await withTrace((m) async {
        final s = await _boot(m, stored: [_big, _adaway], wide: true);

        expect(await s.main(m), big);
        expect(await s.extras(m), {adaway});
        expect(s.api.puts, isEmpty);
        expect(s.toast.shown, isEmpty);
      });
    });

    test("twoGeneralListsFirstInMainOrderIsMain", () async {
      await withTrace((m) async {
        final s = await _boot(m, stored: [_unified, _big], wide: true);

        expect(await s.main(m), big);
        expect(await s.extras(m), {unified});
        expect(s.api.puts, isEmpty);
      });
    });

    test("noMainListIsLeftAsIs", () async {
      await withTrace((m) async {
        final s = await _boot(m, stored: [_adaway], wide: true);

        expect(await s.main(m), isNull);
        expect(await s.extras(m), {adaway});
        expect(s.api.puts, isEmpty);
      });
    });

    test("mainChangeSwapsListsInOneSave", () async {
      await withTrace((m) async {
        final s = await _boot(m, stored: [_small, _nsfw], wide: true);

        await s.actor.selectMainBlocklist(unified, m);
        await _settle();

        expect(s.api.puts, hasLength(1));
        expect(s.api.puts.single.toSet(), {_unified, _nsfw});
        expect(await s.main(m), unified);
        expect(await s.extras(m), {nsfw});
        expect(s.toast.shown, isEmpty);
      });
    });

    test("mainPickTurnsOffEveryOtherGeneralList", () async {
      await withTrace((m) async {
        // Stacked general lists from before the main pick existed.
        final s = await _boot(m, stored: [_small, _big, _nsfw], wide: true);

        await s.actor.selectMainBlocklist(unified, m);
        await _settle();

        expect(s.api.puts.single.toSet(), {_unified, _nsfw});
        expect(await s.main(m), unified);
        expect(await s.extras(m), {nsfw});
        expect(s.toast.shown, isEmpty);
      });
    });

    test("pickingTheStackedMainDropsTheOthers", () async {
      await withTrace((m) async {
        final s = await _boot(m, stored: [_small, _big], wide: true);

        await s.actor.selectMainBlocklist(small, m);
        await _settle();

        expect(s.api.puts.single, [_small]);
        expect(await s.main(m), small);
        expect(await s.extras(m), isEmpty);
      });
    });

    test("failedMainChangeShowsErrorAndPutsBackServerSelection", () async {
      await withTrace((m) async {
        // OISD Small sorts first, so only the stored pick keeps Big as main.
        final s = await _boot(m, stored: [_small, _big], wide: true);
        await Core.get<BlocklistMainPick>().change(m, big.tag);
        expect(await s.main(m), big);

        s.api.fail = true;
        await s.actor.selectMainBlocklist(unified, m);
        await _settle();

        expect(s.toast.errors, ["toast save failed".i18n]);
        expect(s.toast.shown, isEmpty);
        expect(s.api.stored.toSet(), {_small, _big});
        expect(await s.main(m), big);
        expect(await s.extras(m), {small});
      });
    });

    test("failedExtraToggleShowsErrorAndRollsBack", () async {
      await withTrace((m) async {
        final s = await _boot(m, wide: true);
        s.api.fail = true;

        await s.actor.toggleExtraBlocklist(adult, true, m);
        expect(await s.extras(m), {adult}); // Shown before the save.
        await _settle();

        expect(s.toast.errors, ["toast save failed".i18n]);
        expect(s.toast.shown, isEmpty);
        expect(await s.main(m), small);
        expect(await s.extras(m), isEmpty);
      });
    });

    test("olderFailedSaveKeepsNewerPick", () async {
      await withTrace((m) async {
        final s = await _boot(m, stored: [_small, _big], wide: true);
        await s.actor.selectMainBlocklist(unified, m);
        await _settle();

        // The main change waits on the server, then fails after the extra
        // toggle that followed it was saved.
        s.api.failNext = 1;
        final held = s.api.gate = Completer();
        await s.actor.selectMainBlocklist(small, m);
        await _settle();
        await s.actor.toggleExtraBlocklist(adult, true, m);
        await _settle();
        held.complete();
        await _settle();

        expect(s.api.stored.toSet(), {_small, _adult});
        expect(await s.main(m), small);
        expect(await s.extras(m), {adult});
      });
    });

    test("generalListIsNotAnExtra", () async {
      await withTrace((m) async {
        final s = await _boot(m, wide: true);

        await s.actor.toggleExtraBlocklist(big, true, m);
        await _settle();

        expect(s.api.puts, isEmpty);
        expect(await s.extras(m), isEmpty);
      });
    });

    test("pickingAnExtraAsMainDropsTheOldMain", () async {
      await withTrace((m) async {
        final s = await _boot(m, stored: [_small, _big], wide: true);

        await s.actor.selectMainBlocklist(big, m);
        await _settle();

        expect(s.api.puts.single, [_big]);
        expect(await s.main(m), big);
        expect(await s.extras(m), isEmpty);
      });
    });

    test("pickingTheCurrentMainSendsNothing", () async {
      await withTrace((m) async {
        final s = await _boot(m, wide: true);

        await s.actor.selectMainBlocklist(small, m);
        await _settle();

        expect(s.api.puts, isEmpty);
      });
    });

    test("pickingMainWithNoneOnAddsIt", () async {
      await withTrace((m) async {
        final s = await _boot(m, stored: [_adaway], wide: true);

        await s.actor.selectMainBlocklist(small, m);
        await _settle();

        expect(s.api.puts.single.toSet(), {_small, _adaway});
        expect(await s.main(m), small);
      });
    });

    test("extraToggleKeepsMain", () async {
      await withTrace((m) async {
        final s = await _boot(m, wide: true);

        await s.actor.toggleExtraBlocklist(adult, true, m);
        await _settle();
        expect(s.api.puts.last.toSet(), {_small, _adult});
        expect(await s.extras(m), {adult});

        await s.actor.toggleExtraBlocklist(adult, false, m);
        await _settle();
        expect(s.api.puts.last, [_small]);
        expect(await s.main(m), small);
        expect(await s.extras(m), isEmpty);
      });
    });

    test("lastListCannotBeTurnedOff", () async {
      await withTrace((m) async {
        final s = await _boot(m, stored: [_adaway], wide: true);

        await s.actor.toggleExtraBlocklist(adaway, false, m);
        await _settle();

        expect(s.api.puts, isEmpty);
        expect(await s.extras(m), {adaway});
      });
    });

    test("noTapSequenceEmptiesTheLists", () async {
      await withTrace((m) async {
        final s = await _boot(m, wide: true);
        final configs = <UserFilterConfig?>[];
        s.config.onChange.listen((it) => configs.add(it.now));

        // Every main pick and every extra both ways, as the screen offers them.
        for (final key in [big, unified, small]) {
          await s.actor.selectMainBlocklist(key, m);
          await _tapGap();
          for (final extra in [nsfw, adult, adaway]) {
            await s.actor.toggleExtraBlocklist(extra, true, m);
            await _tapGap();
            await s.actor.toggleExtraBlocklist(extra, false, m);
            await _tapGap();
          }
        }
        await _settle();

        expect(configs.where((it) => it == null || it.lists.isEmpty), isEmpty);
        expect(s.api.puts.where((it) => it.isEmpty), isEmpty);
        expect(await s.main(m), small);
        expect(await s.extras(m), isEmpty);
      });
    });
  });

  group("v6 safe search", () {
    const small = BlocklistKey("oisd", "small");
    const adaway = BlocklistKey("adaway", "standard");
    const safeSearch = BlocklistKey(filterSafeSearch, filterOptionSafeSearch);

    test("offByDefault", () async {
      await withTrace((m) async {
        final s = await _boot(m, stored: [], wide: true);

        expect(await s.extras(m), isEmpty);
        expect(s.api.puts, [
          [_small]
        ]);
        expect(s.api.storedSafeSearch, isFalse);
      });
    });

    test("turningOnSendsListAndFlagInOneSave", () async {
      await withTrace((m) async {
        final s = await _boot(m, wide: true);

        await s.actor.toggleExtraBlocklist(safeSearch, true, m);
        await _settle();

        expect(s.api.puts.single.toSet(), {_small, _noSafeSearch});
        expect(s.api.safeSearchPuts, [true]);
        expect(s.api.storedSafeSearch, isTrue);
        expect(await s.main(m), small);
        expect(await s.extras(m), {safeSearch});
        expect(s.toast.errors, isEmpty);
      });
    });

    test("turningOffClearsListAndFlagInOneSave", () async {
      await withTrace((m) async {
        final s = await _boot(m,
            stored: [_small, _noSafeSearch], safeSearch: true, wide: true);

        await s.actor.toggleExtraBlocklist(safeSearch, false, m);
        await _settle();

        expect(s.api.puts, [
          [_small]
        ]);
        expect(s.api.safeSearchPuts, [false]);
        expect(s.api.storedSafeSearch, isFalse);
        expect(await s.extras(m), isEmpty);
      });
    });

    test("loadingItFromTheDeviceSavesNothing", () async {
      await withTrace((m) async {
        final s = await _boot(m,
            stored: [_small, _noSafeSearch], safeSearch: true, wide: true);

        expect(await s.main(m), small);
        expect(await s.extras(m), {safeSearch});
        expect(s.config.present?.configs,
            {FilterConfigKey.safeSearch: true});
        expect(s.api.puts, isEmpty);
      });
    });

    test("listChangeKeepsIt", () async {
      await withTrace((m) async {
        final s = await _boot(m,
            stored: [_small, _noSafeSearch], safeSearch: true, wide: true);

        await s.actor.toggleExtraBlocklist(adaway, true, m);
        await _settle();

        expect(s.api.puts.single.toSet(), {_small, _noSafeSearch, _adaway});
        expect(s.api.safeSearchPuts, [true]);
        expect(await s.extras(m), {safeSearch, adaway});
      });
    });

    test("toggleUndoneBeforeSaveSendsNothing", () async {
      await withTrace((m) async {
        final s = await _boot(m, wide: true);

        await s.actor.toggleExtraBlocklist(safeSearch, true, m);
        await _tapGap();
        await s.actor.toggleExtraBlocklist(safeSearch, false, m);
        await _settle();

        expect(s.api.puts, isEmpty);
        expect(await s.extras(m), isEmpty);
      });
    });

    test("undoneWhileSaveIsInFlightIsSaved", () async {
      await withTrace((m) async {
        final s = await _boot(m, wide: true);
        final held = s.api.gate = Completer();

        await s.actor.toggleExtraBlocklist(safeSearch, true, m);
        await _settle(); // The first save is now waiting on the server.
        await s.actor.toggleExtraBlocklist(safeSearch, false, m);
        held.complete();
        await _settle();

        expect(s.api.safeSearchPuts, [true, false]);
        expect(s.api.stored, [_small]);
        expect(s.api.storedSafeSearch, isFalse);
        expect(await s.extras(m), isEmpty);
      });
    });

    test("failedSaveShowsErrorAndRollsBack", () async {
      await withTrace((m) async {
        final s = await _boot(m, wide: true);
        s.api.fail = true;

        await s.actor.toggleExtraBlocklist(safeSearch, true, m);
        expect(await s.extras(m), {safeSearch}); // Shown before the save.
        await _settle();

        expect(s.toast.errors, ["toast save failed".i18n]);
        expect(await s.extras(m), isEmpty);
        expect(s.config.present?.configs, isEmpty);
      });
    });

    test("failedTurnOffShowsErrorAndPutsItBack", () async {
      await withTrace((m) async {
        final s = await _boot(m,
            stored: [_small, _noSafeSearch], safeSearch: true, wide: true);
        s.api.fail = true;

        await s.actor.toggleExtraBlocklist(safeSearch, false, m);
        await _settle();

        expect(s.toast.errors, ["toast save failed".i18n]);
        expect(await s.extras(m), {safeSearch});
        expect(s.config.present?.configs,
            {FilterConfigKey.safeSearch: true});
      });
    });

    // The shared filter logic treats either half as the filter being on and
    // completes the other, the same as in Family.
    test("flagWithoutListIsCompleted", () async {
      await withTrace((m) async {
        final s = await _boot(m, stored: [_small], safeSearch: true, wide: true);

        expect(await s.extras(m), {safeSearch});
        expect(s.api.puts.single.toSet(), {_small, _noSafeSearch});
        expect(s.api.safeSearchPuts, [true]);
      });
    });

    test("listWithoutFlagIsCompleted", () async {
      await withTrace((m) async {
        final s = await _boot(m, stored: [_small, _noSafeSearch], wide: true);

        expect(await s.extras(m), {safeSearch});
        expect(s.api.puts.single.toSet(), {_small, _noSafeSearch});
        expect(s.api.safeSearchPuts, [true]);
      });
    });

    test("aloneStillGetsTheDefaultLists", () async {
      await withTrace((m) async {
        // None of the device's lists is in the catalog any more.
        final s = await _boot(m,
            stored: ["id-gone"], safeSearch: true, wide: true);

        expect(await s.main(m), small);
        expect(await s.extras(m), {safeSearch});
        expect(s.api.stored.toSet(), {_small, _noSafeSearch});
        expect(s.api.storedSafeSearch, isTrue);
      });
    });

    test("doesNotCountAsTheLastList", () async {
      await withTrace((m) async {
        final s = await _boot(m,
            stored: [_adaway, _noSafeSearch], safeSearch: true, wide: true);

        await s.actor.toggleExtraBlocklist(adaway, false, m);
        await _settle();

        expect(s.api.puts, isEmpty);
        expect(await s.extras(m), {adaway, safeSearch});
      });
    });
  });
}
