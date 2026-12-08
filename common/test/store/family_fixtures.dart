import 'package:common/src/app_variants/family/module/device_v3/device.dart';
import 'package:common/src/app_variants/family/module/family/family.dart';
import 'package:common/src/app_variants/family/module/profile/profile.dart';
import 'package:common/src/core/core.dart';
import 'package:common/src/features/api/domain/api.dart' as api;
import 'package:common/src/features/filter/domain/filter.dart';
import 'package:common/src/platform/account/account.dart';
import 'package:common/src/platform/account/api.dart';
import 'package:common/src/platform/app/channel.pg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobx/mobx.dart';

import '../golden/fake_http.dart';
import '../golden/fixtures.dart';
import 'showcase.dart';

/// A parent with four child devices on the Child profile. Actors do not run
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

  final devices = showcaseChildrenJson().map(JsonDevice.fromJson).toList();
  Core.get<DeviceActor>().devices = devices;

  Core.get<FamilyDevicesValue>().now = FamilyDevices([
    for (var i = 0; i < devices.length; i++)
      FamilyDevice(
        device: devices[i],
        profile: child,
        stats: showcaseChildStats(showcaseChildren[i], i),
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
