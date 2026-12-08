import 'dart:convert';

import 'package:common/src/features/api/domain/api.dart';
import 'package:flutter/foundation.dart';

/// Serves canned API responses by path, so screens that fetch on open
/// (Privacy Pulse) render real content. Timestamps are relative to now, so
/// labels like "2 minutes ago" and the hourly buckets stay the same every run.
class FakeHttpChannel with HttpChannel {
  /// The response body for a [type] request to [url]. Subclasses serve other
  /// data (the store screenshots) and fall back to this for the rest.
  @visibleForOverriding
  String respond(String url, String type) {
    final uri = Uri.parse(url);
    final params = uri.queryParameters;
    // Family reuses one path for several methods, so its routes key on both.
    switch ('$type ${uri.path}') {
      case 'GET /v3/customlist':
        return jsonEncode({'customlist': []});
      case 'GET /v3/activity':
        if ((params['start'] ?? '').isNotEmpty) return jsonEncode({'activity': []});
        // Later in a long run than the v6 screens; relative to the request so
        // "2 minutes ago" cannot tip over a minute boundary.
        return _activity(params['action'], now: DateTime.now().toUtc());
      case 'GET /v3/device':
        return jsonEncode({'devices': [...familyDevicesJson, _linkingDeviceJson]});
      case 'POST /v3/device':
        return jsonEncode({'device': _linkingDeviceJson});
      case 'DELETE /v3/device':
        return jsonEncode({});
      case 'POST /v3/auth/token':
        return jsonEncode({
          'token': 'a.b.c',
          'device_tag': _linkingDeviceJson['device_tag'],
          'expires': _now.add(const Duration(hours: 1)).toIso8601String(),
          'scopes': [],
        });
    }
    switch (uri.path) {
      case '/v2/stats':
        return _stats(params['since'] ?? '24h');
      case '/v2/activity/toplist':
        return _toplist(params['action'] ?? 'blocked', params['range'] ?? '24h');
      case '/v2/activity':
        // A non-empty start asks for the page before it; there is only one page.
        if ((params['start'] ?? '').isNotEmpty) return jsonEncode({'activity': []});
        return _activity(params['action'], now: DateTime.now().toUtc());
      case '/v2/activity/devices':
        return jsonEncode({
          'devices': [
            {'device_name': 'Pixel', 'last_seen': DateTime.now().toUtc().toIso8601String()},
          ]
        });
      case '/v2/customlist':
        return jsonEncode({'customlist': []});
    }
    throw Exception('FakeHttpChannel: no response for $type ${uri.path}');
  }

  @override
  Future<String> doGet(String url) async => respond(url, 'GET');

  @override
  Future<String> doRequest(String url, String? payload, String type) async =>
      respond(url, type);

  @override
  Future<String> doRequestWithHeaders(
          String url, String? payload, String type, Map<String?, String?> h) async =>
      respond(url, type);
}

/// The Family child devices, as `v3/device` lists them. Seeded by the Family
/// store set too, so the heartbeat poll returns what the screens show.
final familyDevicesJson = <Map<String, dynamic>>[
  _familyDevice('a1b2c3d4e5f', "Emma's iPad"),
  _familyDevice('b2c3d4e5f6a', "Leo's phone", schedule: {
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
  }),
  _familyDevice('c3d4e5f6a1b', 'Living room TV'),
];

const familyParentProfileId = 'profileParent01';
const familyChildProfileId = 'profileChild01';

Map<String, dynamic> _familyDevice(String tag, String alias, {Map<String, dynamic>? schedule}) => {
      'device_tag': tag,
      'alias': alias,
      'mode': 'on',
      'retention': '24h',
      'profile_id': familyChildProfileId,
      'last_heartbeat': '2026-10-14T15:00:00Z',
      if (schedule != null) 'schedule': schedule,
    };

// The device the link sheet creates. It never sends a heartbeat, so the sheet
// keeps showing its QR code.
final _linkingDeviceJson = <String, dynamic>{
  'device_tag': 'd4e5f6a1b2c',
  'alias': 'Panda',
  'mode': 'on',
  'retention': '24h',
  'profile_id': familyChildProfileId,
  'last_heartbeat': '',
};

final _now = DateTime.now().toUtc();
int get _nowSeconds => _now.millisecondsSinceEpoch ~/ 1000;

// Requests per hour over the last 48 hours, newest last.
const _allowedPerHour = [3, 1, 0, 0, 0, 0, 1, 4, 6, 5, 4, 3, 5, 6, 4, 3, 5, 6, 7, 5, 4, 3, 2, 3];
const _blockedPerHour = [1, 0, 0, 0, 0, 0, 0, 2, 3, 2, 1, 1, 2, 3, 2, 1, 2, 3, 4, 3, 2, 1, 1, 2];

String _stats(String since) {
  final days = since == '1w' ? 7 : (since == '2w' ? 14 : 0);
  final step = days > 0 ? 24 * 3600 : 3600;
  final points = days > 0 ? days : 48;

  List<Map<String, String>> dps(List<int> perHour, int scale) => [
        for (var i = 0; i < points; i++)
          {
            'timestamp': '${_nowSeconds - (points - 1 - i) * step}',
            'value': '${perHour[i % perHour.length] * scale}',
          }
      ];

  final scale = days > 0 ? 60 : 1;
  return jsonEncode({
    'total_allowed': '1840',
    'total_blocked': '412',
    'stats': {
      'metrics': [
        {'tags': {'action': 'allowed'}, 'dps': dps(_allowedPerHour, scale)},
        {'tags': {'action': 'blocked'}, 'dps': dps(_blockedPerHour, scale)},
      ],
    },
  });
}

String _toplist(String action, String range) {
  final entries = action == 'blocked'
      ? {
          'doubleclick.net': 14,
          'google-analytics.com': 9,
          'app-measurement.com': 7,
          'graph.facebook.com': 5,
          'ads.mopub.com': 3,
        }
      : {
          'apple.com': 22,
          'gstatic.com': 17,
          'googleapis.com': 12,
          'icloud.com': 8,
          'github.com': 4,
        };
  return jsonEncode({
    'toplist': [
      {
        'action': action,
        'entries': [
          for (final e in entries.entries) {'name': e.key, 'count': e.value}
        ],
      }
    ],
    'window': {
      'label': range,
      'start': _now.subtract(const Duration(hours: 24)).toIso8601String(),
      'end': _now.toIso8601String(),
    },
    'level': '1',
    'limit': 12,
  });
}

String _activity(String? action, {DateTime? now}) {
  const blocked = ['doubleclick.net', 'app-measurement.com', 'google-analytics.com'];
  const allowed = ['apple.com', 'gstatic.com', 'news.ycombinator.com', 'github.com'];
  final domains = action == 'block' ? blocked : (action == 'allow' ? allowed : [...blocked, ...allowed]);
  return jsonEncode({
    'activity': [
      for (var i = 0; i < domains.length; i++)
        {
          'device_name': 'Pixel',
          'domain_name': domains[i],
          'action': blocked.contains(domains[i]) ? 'block' : 'allow',
          'list': blocked.contains(domains[i]) ? '05ea377c9a64cba97bf8a6f38cb3a7fa' : '',
          'timestamp': (now ?? _now).subtract(Duration(minutes: 2 + i * 3)).toIso8601String(),
        }
    ],
  });
}
