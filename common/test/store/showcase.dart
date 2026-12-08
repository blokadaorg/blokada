import 'dart:convert';
import 'dart:math' as math;

import 'package:common/src/core/core.dart';
import 'package:common/src/features/api/domain/api.dart' as api;
import 'package:common/src/features/filter/domain/filter.dart';
import 'package:common/src/features/plus/domain/gateway/gateway.dart';
import 'package:common/src/features/plus/domain/lease/lease.dart';
import 'package:common/src/features/plus/domain/plus.dart';
import 'package:common/src/platform/account/account.dart';
import 'package:common/src/platform/account/api.dart';
import 'package:common/src/platform/app/channel.pg.dart';
import 'package:common/src/platform/device/device.dart';
import 'package:common/src/platform/stats/model.dart';
import 'package:common/src/platform/stats/stats.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobx/mobx.dart';

import '../golden/fake_http.dart';
import '../golden/fixtures.dart';

/// Showcase data for the store screenshots: a believable day of one household,
/// busier than the v6 golden fixtures (which must not change). Hosts are ad-tech
/// and analytics services or neutral sites, never consumer brands (App Store
/// rules on third-party trademarks). Example data only.

/// The hour of day the screenshots are taken at: the charts end in the evening
/// peak, with the night and the morning peak visible before it.
const showcaseHour = 21;

/// When the seeded (not fetched) stats were last updated.
final showcaseLatest = DateTime(2026, 10, 14, showcaseHour);

/// Blocked requests on the phone per hour of day, 0:00 to 23:00: quiet at
/// night, a morning peak, a busy evening.
const _blockedByHour = [
  38, 21, 13, 9, 8, 12, 41, 168, 254, 221, 176, 162, //
  197, 214, 171, 158, 183, 226, 268, 301, 322, 276, 187, 94,
];

/// Allowed requests per hour of day, a few times the blocked ones.
const _allowedByHour = [
  172, 88, 57, 44, 39, 61, 189, 702, 1046, 931, 812, 774, //
  869, 921, 793, 731, 818, 947, 1132, 1268, 1311, 1164, 836, 431,
];

/// A deterministic wobble of about ±[amount] around 1, so no two hours or days
/// repeat exactly.
double _wobble(int i, {double amount = 0.08, int seed = 0}) =>
    1 + amount * math.sin(i * 1.7 + seed * 2.3) * math.cos(i * 0.6 + seed);

/// The last [hours] hourly values, oldest first, ending at [endHour]. Hours of
/// the earlier day are scaled by [earlier] so the 24 h delta is not zero.
List<int> _hourly(
  List<int> byHour,
  int hours, {
  int endHour = showcaseHour,
  double scale = 1,
  double earlier = 0.92,
  int seed = 0,
}) {
  return [
    for (var i = 0; i < hours; i++)
      () {
        final hoursAgo = hours - 1 - i;
        final hour = (endHour - hoursAgo) % 24;
        final day = hoursAgo >= 24 ? earlier : 1.0;
        return (byHour[hour] * scale * day * _wobble(i, seed: seed)).round();
      }(),
  ];
}

int _sum(List<int> v) => v.fold(0, (a, b) => a + b);

/// Daily totals, oldest first, for the last [days] days ending today. Weekends
/// (the 3rd and 4th day back) are a little busier.
List<int> _daily(List<int> byHour, int days, {double scale = 1}) {
  final day = _sum(byHour) * scale;
  return [
    for (var i = 0; i < days; i++)
      () {
        final daysAgo = days - 1 - i;
        final weekend = (daysAgo % 7 == 3 || daysAgo % 7 == 4) ? 1.12 : 1.0;
        final older = daysAgo >= 7 ? 0.9 : 1.0;
        return (day * weekend * older * _wobble(i, amount: 0.07, seed: 3)).round();
      }(),
  ];
}

/// The phone's hourly stats for the last 24 h, as StatsStore holds them.
UiStats showcasePhoneStats() {
  final allowed = _hourly(_allowedByHour, 24);
  final blocked = _hourly(_blockedByHour, 24);
  return UiStats(
    totalAllowed: _allTimeAllowed,
    totalBlocked: _allTimeBlocked,
    allowedHistogram: allowed,
    blockedHistogram: blocked,
    toplist: [
      for (final e in _blockedTop.entries) UiToplistEntry(null, e.key, true, e.value),
      for (final e in _allowedTop.entries) UiToplistEntry(null, e.key, false, e.value),
    ],
    avgDayTotal: ((_sum(allowed) + _sum(blocked)) * 0.95).round(),
    avgDayAllowed: (_sum(allowed) * 0.95).round(),
    avgDayBlocked: (_sum(blocked) * 0.95).round(),
    latestTimestamp: showcaseLatest.millisecondsSinceEpoch,
  );
}

const _allTimeBlocked = 284913;
const _allTimeAllowed = 1306480;

/// Top blocked hosts on the phone over 24 h, by eTLD+1.
const _blockedTop = {
  'appsflyer.com': 412,
  'amplitude.com': 356,
  'adjust.com': 298,
  'braze.com': 241,
  'applovin.com': 187,
  'pubmatic.com': 164,
  'taboola.com': 139,
  'scorecardresearch.com': 118,
  'mixpanel.com': 97,
  'adnxs.com': 85,
  'criteo.com': 72,
  'onesignal.com': 61,
};

/// Top allowed sites over 24 h: neutral, brand-free hosts.
const _allowedTop = {
  'blocka.net': 1284,
  'openstreetmap.org': 1093,
  'jsdelivr.net': 871,
  'mastodon.social': 762,
  'lichess.org': 618,
  'archive.org': 544,
  'ntp.org': 431,
  'codeberg.org': 327,
  'weather.gov': 258,
  'gutenberg.org': 196,
};

/// Subdomains the domain details list, by eTLD+1, with their share of its count.
const _subdomains = {
  'appsflyer.com': {
    'events.appsflyer.com': 0.58,
    'inapps.appsflyer.com': 0.29,
    'sdk.appsflyer.com': 0.13,
  },
  'amplitude.com': {'api2.amplitude.com': 0.81, 'sr-client-cfg.amplitude.com': 0.19},
  'adjust.com': {'app.adjust.com': 0.64, 'gdpr.adjust.com': 0.21, 'view.adjust.com': 0.15},
  'braze.com': {'sdk.iad-01.braze.com': 0.73, 'sondheim.braze.com': 0.27},
  'applovin.com': {'ms.applovin.com': 0.47, 'rt.applovin.com': 0.33, 'd.applovin.com': 0.2},
};

/// The account's devices with recent activity.
const showcaseActivityDevices = ['iPhone', 'MacBook', 'iPad', 'Living room TV'];

/// Recent requests, newest first: (host, blocked, seconds ago, device).
const _recent = [
  ('events.appsflyer.com', true, 4, 'iPhone'),
  ('tile.openstreetmap.org', false, 9, 'iPhone'),
  ('api2.amplitude.com', true, 21, 'iPhone'),
  ('api.blocka.net', false, 38, 'MacBook'),
  ('app.adjust.com', true, 52, 'iPhone'),
  ('cdn.jsdelivr.net', false, 71, 'MacBook'),
  ('sdk.iad-01.braze.com', true, 88, 'iPad'),
  ('mastodon.social', false, 104, 'iPhone'),
  ('ms.applovin.com', true, 131, 'iPad'),
  ('lichess.org', false, 158, 'iPad'),
  ('ads.pubmatic.com', true, 186, 'Living room TV'),
  ('sb.scorecardresearch.com', true, 214, 'iPhone'),
  ('archive.org', false, 247, 'MacBook'),
  ('cdn.taboola.com', true, 281, 'iPhone'),
  ('pool.ntp.org', false, 318, 'Living room TV'),
  ('api.mixpanel.com', true, 352, 'MacBook'),
  ('codeberg.org', false, 397, 'MacBook'),
  ('ib.adnxs.com', true, 433, 'iPhone'),
  ('api.weather.gov', false, 489, 'iPhone'),
  ('dis.criteo.com', true, 541, 'iPad'),
  ('api.onesignal.com', true, 604, 'iPhone'),
  ('www.gutenberg.org', false, 662, 'iPad'),
];

/// Recent requests of a Family child device: (host, blocked, seconds ago).
const _familyRecent = [
  ('ms.applovin.com', true, 3),
  ('lichess.org', false, 11),
  ('events.appsflyer.com', true, 26),
  ('www.gutenberg.org', false, 44),
  ('ads.pubmatic.com', true, 63),
  ('tile.openstreetmap.org', false, 79),
  ('api2.amplitude.com', true, 97),
  ('d.applovin.com', true, 118),
  ('archive.org', false, 142),
  ('app.adjust.com', true, 171),
  ('cdn.jsdelivr.net', false, 203),
  ('cdn.taboola.com', true, 238),
  ('api.weather.gov', false, 276),
  ('sdk.iad-01.braze.com', true, 309),
  ('codeberg.org', false, 352),
  ('ib.adnxs.com', true, 398),
  ('pool.ntp.org', false, 447),
  ('dis.criteo.com', true, 502),
];

/// The blocklists the activity rows name, by hash id: (id, vendor/variant).
const showcaseLists = [
  ('05ea377c9a64cba97bf8a6f38cb3a7fa', 'oisd/small'),
  ('1c0a2e6f8b3d4a5e9f7c6b5a4d3e2f10', 'goodbyeads/standard'),
  ('2d1b3f7a9c4e5b6fa08d7c6b5e4f3a21', 'adaway/standard'),
];

/// Family child devices on the Child profile: tag, name, the hours-of-day shape
/// of their use, and how busy they are. One has a bedtime schedule.
class ShowcaseChild {
  const ShowcaseChild(this.tag, this.alias, this.shape, this.scale, {this.schedule = false});

  final String tag;
  final String alias;
  final List<double> shape;
  final double scale;
  final bool schedule;
}

/// A school-day tablet: a little before school, busy afternoon and evening.
const _afternoon = <double>[
  0.02, 0, 0, 0, 0, 0, 0.05, 0.35, 0.2, 0.05, 0.04, 0.05, //
  0.12, 0.3, 0.62, 0.8, 0.95, 0.88, 0.7, 0.9, 1.0, 0.55, 0.12, 0.04,
];

/// A phone: morning commute, lunch, after school, late evening.
const _phone = <double>[
  0.06, 0.01, 0, 0, 0, 0, 0.1, 0.7, 0.85, 0.3, 0.2, 0.25, //
  0.75, 0.45, 0.35, 0.9, 0.72, 0.6, 0.8, 0.95, 0.68, 0.4, 0.15, 0.08,
];

/// A shared TV: weekend mornings and the evening film.
const _tv = <double>[
  0, 0, 0, 0, 0, 0, 0, 0.15, 0.3, 0.2, 0.05, 0, //
  0, 0, 0.05, 0.1, 0.2, 0.45, 0.85, 1.0, 0.95, 0.7, 0.2, 0,
];

/// A younger child's tablet: mornings and early evening, in bed by eight.
const _early = <double>[
  0, 0, 0, 0, 0, 0, 0.2, 0.6, 0.45, 0.3, 0.5, 0.4, //
  0.25, 0.35, 0.55, 0.7, 0.9, 1.0, 0.75, 0.2, 0.02, 0, 0, 0,
];

const showcaseChildren = [
  ShowcaseChild('a1b2c3d4e5f', "Emma's iPad", _afternoon, 1.0),
  ShowcaseChild('b2c3d4e5f6a', "Leo's iPhone", _phone, 0.8, schedule: true),
  ShowcaseChild('c3d4e5f6a1b', 'Living room TV', _tv, 0.65),
  ShowcaseChild('e5f6a1b2c3d', "Mia's tablet", _early, 0.55),
];

/// Hourly stats of [child] for the last 24 h, as FamilyActor computes them.
UiStats showcaseChildStats(ShowcaseChild child, int seed) {
  // Peak hour: about 260 allowed and 70 blocked requests at scale 1.
  List<int> series(double peak, int salt) => _hourly(
    [for (final v in child.shape) (v * peak).round()],
    24,
    scale: child.scale,
    seed: seed * 5 + salt,
  ).map((v) => (v * (1 + 0.25 * math.sin(v * 0.37 + seed))).round()).toList();
  final allowed = series(260, 1);
  final blocked = series(70, 2);
  int s(int v) => (v * child.scale).round();
  return UiStats(
    totalAllowed: s(186400),
    totalBlocked: s(42150),
    allowedHistogram: allowed,
    blockedHistogram: blocked,
    toplist: [
      for (final e in _blockedTop.entries.take(4))
        UiToplistEntry(null, e.key, true, s(e.value ~/ 3)),
      for (final e in _allowedTop.entries.skip(1).take(4))
        UiToplistEntry(null, e.key, false, s(e.value ~/ 3)),
    ],
    avgDayTotal: ((_sum(allowed) + _sum(blocked)) * 1.08).round(),
    avgDayAllowed: (_sum(allowed) * 1.06).round(),
    avgDayBlocked: (_sum(blocked) * 1.1).round(),
    latestTimestamp: showcaseLatest.millisecondsSinceEpoch,
  );
}

/// The Family child devices as `v3/device` lists them.
List<Map<String, dynamic>> showcaseChildrenJson() => [
  for (final c in showcaseChildren)
    {
      'device_tag': c.tag,
      'alias': c.alias,
      'mode': 'on',
      'retention': '24h',
      'profile_id': familyChildProfileId,
      'last_heartbeat': '2026-10-14T21:00:00Z',
      if (c.schedule)
        'schedule': {
          'paused': false,
          'rules': [
            {
              'profile_id': familyChildProfileId,
              'weekdays': [1, 2, 3, 4, 5],
              'windows': [
                {'start_minute': 21 * 60, 'end_minute': 7 * 60},
              ],
            },
          ],
        },
    },
];

/// Serves the showcase data for the endpoints the store shots fetch, and the
/// golden fixtures for the rest.
class ShowcaseHttpChannel extends FakeHttpChannel {
  @override
  String respond(String url, String type) {
    final uri = Uri.parse(url);
    final params = uri.queryParameters;
    final now = DateTime.now().toUtc();
    switch ('$type ${uri.path}') {
      case 'GET /v3/device':
        // Keep the golden's linking device, so the link sheet keeps its QR code.
        final golden = (jsonDecode(super.respond(url, type))['devices'] as List)
            .cast<Map<String, dynamic>>();
        return jsonEncode({
          'devices': [...showcaseChildrenJson(), golden.last],
        });
      case 'GET /v3/activity':
        if ((params['start'] ?? '').isNotEmpty) return jsonEncode({'activity': []});
        return _familyActivity(params['device_tag'] ?? '', params['action'], now);
      case 'GET /v3/list':
        return jsonEncode({
          'lists': [
            for (final (id, tag) in showcaseLists)
              // Not under mirror/v5/: the catalog checks are for the real catalog.
              {
                'id': id,
                'name': 'showcase/v5/$tag/hosts.txt',
                'managed': true,
                'is_allowlist': false,
              },
          ],
        });
    }
    switch (uri.path) {
      case '/v2/stats':
        return _stats(params['since'] ?? '24h', params['domain'] ?? '', now);
      case '/v2/activity/toplist':
        return _toplist(
          params['action'] ?? 'blocked',
          params['range'] ?? '24h',
          int.tryParse(params['level'] ?? '1') ?? 1,
          params['domain'] ?? '',
          now,
        );
      case '/v2/activity':
        if ((params['start'] ?? '').isNotEmpty) return jsonEncode({'activity': []});
        return _activity(params['action'], params['domain'] ?? '', now);
      case '/v2/activity/devices':
        return jsonEncode({
          'devices': [
            for (final (i, d) in showcaseActivityDevices.indexed)
              {
                'device_name': d,
                'last_seen': now.subtract(Duration(minutes: i * 7)).toIso8601String(),
              },
          ],
        });
    }
    return super.respond(url, type);
  }
}

String _stats(String since, String domain, DateTime now) {
  final nowSeconds = now.millisecondsSinceEpoch ~/ 1000;
  // A domain's chart is its share of the phone's traffic.
  final share = domain.isEmpty ? 1.0 : _shareOf(domain);
  final List<int> allowed, blocked;
  final int step;
  if (since == '1w' || since == '2w') {
    final days = since == '1w' ? 7 : 14;
    allowed = _daily(_allowedByHour, days, scale: share);
    blocked = _daily(_blockedByHour, days, scale: share);
    step = 24 * 3600;
  } else {
    allowed = _hourly(_allowedByHour, 48, scale: share);
    blocked = _hourly(_blockedByHour, 48, scale: share);
    step = 3600;
  }
  // A blocked domain has no allowed requests and the other way round.
  final blockedDomain = domain.isNotEmpty && _isBlocked(domain);
  final allowedDomain = domain.isNotEmpty && !blockedDomain;

  List<Map<String, String>> dps(List<int> v) => [
    for (var i = 0; i < v.length; i++)
      {'timestamp': '${nowSeconds - (v.length - 1 - i) * step}', 'value': '${v[i]}'},
  ];

  return jsonEncode({
    'total_allowed': '$_allTimeAllowed',
    'total_blocked': '$_allTimeBlocked',
    'stats': {
      'metrics': [
        {
          'tags': {'action': 'allowed'},
          'dps': dps(blockedDomain ? List.filled(allowed.length, 0) : allowed),
        },
        {
          'tags': {'action': 'blocked'},
          'dps': dps(allowedDomain ? List.filled(blocked.length, 0) : blocked),
        },
      ],
    },
  });
}

String _etld1(String host) {
  final parts = host.split('.');
  return parts.length <= 2 ? host : parts.sublist(parts.length - 2).join('.');
}

bool _isBlocked(String domain) => _blockedTop.containsKey(_etld1(domain));

double _shareOf(String domain) {
  final key = _etld1(domain);
  final blocked = _blockedTop[key];
  if (blocked != null) return blocked / _sum(_blockedByHour) * _subShare(domain);
  final allowed = _allowedTop[key] ?? 50;
  return allowed / _sum(_allowedByHour) * _subShare(domain);
}

double _subShare(String domain) => _subdomains[_etld1(domain)]?[domain] ?? 1.0;

String _toplist(String action, String range, int level, String domain, DateTime now) {
  final blocked = action == 'blocked';
  final week = range == '7d';
  final Map<String, int> entries;
  if (level >= 2 && domain.isNotEmpty) {
    final total =
        (_blockedTop[_etld1(domain)] ?? _allowedTop[_etld1(domain)] ?? 40) * (week ? 7 : 1);
    final subs = _subdomains[_etld1(domain)] ?? {'www.${_etld1(domain)}': 0.7, _etld1(domain): 0.3};
    entries = {for (final e in subs.entries) e.key: (total * e.value).round()};
  } else {
    final top = blocked ? _blockedTop : _allowedTop;
    entries = {
      for (final (i, e) in top.entries.indexed)
        e.key: week ? (e.value * (6.6 + 0.4 * math.sin(i * 1.3))).round() : e.value,
    };
  }
  return jsonEncode({
    'toplist': [
      {
        'action': action,
        'entries': [
          for (final e in entries.entries) {'name': e.key, 'count': e.value},
        ],
      },
    ],
    'window': {
      'label': range,
      'start': now.subtract(Duration(days: week ? 7 : 1)).toIso8601String(),
      'end': now.toIso8601String(),
    },
    'level': '$level',
    'limit': 12,
  });
}

Map<String, dynamic> _row(String host, bool blocked, int secondsAgo, String device, DateTime now) =>
    {
      'device_name': device,
      'domain_name': host,
      'action': blocked ? 'block' : 'allow',
      'list': blocked ? showcaseLists[host.length % showcaseLists.length].$1 : '',
      'timestamp': now.subtract(Duration(seconds: secondsAgo)).toIso8601String(),
    };

bool _matches(String? action, bool blocked) =>
    action == null || action.isEmpty || (action == 'block') == blocked;

String _activity(String? action, String domain, DateTime now) {
  return jsonEncode({
    'activity': [
      for (final (host, blocked, ago, device) in _recent)
        if (_matches(action, blocked) && (domain.isEmpty || _etld1(host) == _etld1(domain)))
          _row(host, blocked, ago, device, now),
    ],
  });
}

String _familyActivity(String tag, String? action, DateTime now) {
  final child = showcaseChildren.firstWhere(
    (c) => c.tag == tag,
    orElse: () => showcaseChildren.first,
  );
  final shift = showcaseChildren.indexOf(child) * 7;
  return jsonEncode({
    'activity': [
      for (final (host, blocked, ago) in _familyRecent)
        if (_matches(action, blocked)) _row(host, blocked, ago + shift, child.alias, now),
    ],
  });
}

/// When the account (and its leases) runs out: a year after the data's day.
/// Fixed, so the captures stay the same; once the wall clock passes it, Settings
/// shows the account as inactive and the date needs moving on.
const showcaseActiveUntil = '2027-10-14T00:00:00Z';

/// An active account of [type] (`cloud`, `plus`), like seedCloudAccount but with
/// a believable expiry.
Future<void> seedShowcaseAccount(WidgetTester tester, String type) async {
  // The API layer reads the id from AccountId, which AccountStore sets on load.
  await tester.runAsync(() => Core.get<api.AccountId>().change(Markers.testing, 'testaccount01'));
  runInAction(() {
    Core.get<AccountStore>().account = AccountState(
      'testaccount01',
      JsonAccount(id: 'testaccount01', activeUntil: showcaseActiveUntil, active: true, type: type),
    );
  });
}

/// This phone, named as the activity rows name it.
void seedShowcaseDevice() {
  runInAction(() {
    final device = Core.get<DeviceStore>();
    device.deviceTag = '285d3487ac9';
    device.deviceAlias = 'iPhone';
    device.cloudEnabled = true;
    device.retention = '24h';
  });
}

void seedShowcaseStats() {
  runInAction(() {
    final stats = Core.get<StatsStore>();
    stats.stats = showcasePhoneStats();
    stats.hasStats = true;
  });
}

/// Plus switched on and connected to New York, like seedPlusActive.
Future<void> seedShowcasePlusActive(WidgetTester tester) async {
  await tester.runAsync(() async {
    await Core.get<PlusEnabledValue>().change(Markers.testing, true);
    // No country: the flag emoji has no glyph in the test fonts.
    await Core.get<CurrentGatewayValue>().change(
      Markers.testing,
      Gateway(
        'gatewayPublicKey02=',
        'us-east1',
        'new-york',
        10,
        '192.0.2.20',
        '2001:db8::20',
        51820,
        null,
      ),
    );
  });
  seedAppStatus(AppStatus.activatedPlus);
}

/// A household's devices on Plus; this phone first, as the same instance as the
/// current lease, so the list marks it.
Future<void> seedShowcaseVpnDevices(WidgetTester tester) async {
  Lease lease(String alias, int n) => Lease(
    accountId: 'testaccount01',
    publicKey: 'devicePublicKey0$n=',
    gatewayId: 'gatewayPublicKey02=',
    expires: showcaseActiveUntil,
    alias: alias,
    vip4: '10.143.0.$n',
    vip6: 'fdad:b10c:a::$n',
  );
  final iphone = lease('iPhone', 1);
  await tester.runAsync(() async {
    await Core.get<LeasesValue>().change(Markers.testing, [
      iphone,
      lease('MacBook', 2),
      lease('iPad', 3),
      lease('Living room TV', 4),
      lease('Work laptop', 5),
      lease("Anna's iPhone", 6),
    ]);
    await Core.get<CurrentLeaseValue>().change(Markers.testing, iphone);
  });
}

/// Loads the blocklist catalog, so activity details name the list that blocked.
Future<void> seedShowcaseLists(WidgetTester tester) async {
  await tester.runAsync(() => Core.get<FilterActor>().maybeGetLists(Markers.testing));
}

/// The default main list with a few extras switched on.
Future<void> seedShowcaseBlocklists(WidgetTester tester) async {
  await tester.runAsync(
    () => Core.get<SelectedFilters>().change(Markers.testing, [
      FilterSelection('oisd', ['small']),
      FilterSelection('goodbyeads', ['standard']),
      FilterSelection('adaway', ['standard']),
      FilterSelection('phishingarmy', ['standard']),
      FilterSelection('urlhaus', ['standard']),
    ]),
  );
}
