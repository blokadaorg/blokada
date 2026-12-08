import 'package:common/src/app_variants/family/module/device_v3/device.dart';
import 'package:common/src/app_variants/family/module/family/family.dart';
import 'package:common/src/app_variants/family/module/profile/profile.dart';
import 'package:common/src/core/core.dart';
import 'package:common/src/features/api/domain/api.dart' as api;
import 'package:common/src/features/filter/domain/filter.dart';
import 'package:common/src/platform/account/account.dart';
import 'package:common/src/platform/account/api.dart';
import 'package:common/src/platform/app/channel.pg.dart';
import 'package:common/src/platform/stats/model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobx/mobx.dart';

import '../golden/fake_http.dart';
import '../golden/fixtures.dart';

/// A parent with three child devices on the Child profile. Actors do not run
/// in tests, so the values FamilyActor would compute are set directly.
Future<void> seedFamily(WidgetTester tester) async {
  await tester.runAsync(() async {
    await Core.get<api.AccountId>().change(Markers.testing, 'testaccount01');
    // Otherwise the first device card slides open on its own to hint at its action.
    await Core.get<SlidableOnboarding>().change(Markers.testing, true);
    await Core.get<SelectedFilters>().change(Markers.testing, [
      FilterSelection(filterSafeSearch, [filterOptionSafeSearch]),
      FilterSelection(filterAds, [filterOptionPrimary]),
      FilterSelection(filterAdult, [filterOptionPorn]),
      FilterSelection('meta_gambling', [filterOptionPrimary]),
    ]);
  });
  runInAction(() {
    Core.get<AccountStore>().account = AccountState(
      'testaccount01',
      JsonAccount(
        id: 'testaccount01',
        activeUntil: '2099-01-01T00:00:00Z',
        active: true,
        type: 'family',
      ),
    );
  });

  final parent = JsonProfile(
      profileId: familyParentProfileId, alias: 'Parent (parent)', lists: [], safeSearch: false);
  final child = JsonProfile(
      profileId: familyChildProfileId, alias: 'Child (child)', lists: [], safeSearch: true);
  // The link sheet reuses the Child profile instead of creating one.
  Core.get<ProfileActor>().profiles = [parent, child];

  final devices = familyDevicesJson.map(JsonDevice.fromJson).toList();
  Core.get<DeviceActor>().devices = devices;

  Core.get<FamilyDevicesValue>().now = FamilyDevices([
    for (var i = 0; i < devices.length; i++)
      FamilyDevice(
        device: devices[i],
        profile: child,
        stats: _stats(const [1.0, 0.6, 0.3][i]),
        thisDevice: false,
        linked: true,
      ),
  ], true);
  Core.get<ParentDeviceProtectionOwnerValue>().now = ParentDeviceProtectionOwner.none;
  Core.get<FamilyPhaseValue>().now = FamilyPhase.parentHasDevices;

  seedAppStatus(AppStatus.activatedCloud);
}

/// The device the device routes open on.
FamilyDevice firstFamilyDevice() => Core.get<FamilyDevicesValue>().now.entries.first;

/// Hourly stats like [seedStats], scaled so each device's chart differs.
UiStats _stats(double scale) {
  const allowed = [3, 1, 0, 0, 0, 0, 1, 4, 6, 5, 4, 3, 5, 6, 4, 3, 5, 6, 7, 5, 4, 3, 2, 3];
  const blocked = [1, 0, 0, 0, 0, 0, 0, 2, 3, 2, 1, 1, 2, 3, 2, 1, 2, 3, 4, 3, 2, 1, 1, 2];
  int s(int v) => (v * 10 * scale).round();
  return UiStats(
    totalAllowed: s(184),
    totalBlocked: s(41),
    allowedHistogram: allowed.map(s).toList(),
    blockedHistogram: blocked.map(s).toList(),
    toplist: [
      UiToplistEntry(null, 'doubleclick.net', true, s(14)),
      UiToplistEntry(null, 'google-analytics.com', true, s(9)),
      UiToplistEntry(null, 'apple.com', false, s(22)),
      UiToplistEntry(null, 'gstatic.com', false, s(17)),
    ],
    avgDayTotal: s(12),
    avgDayAllowed: s(9),
    avgDayBlocked: s(4),
    latestTimestamp: DateTime(2026, 10, 14, 15).millisecondsSinceEpoch,
  );
}
