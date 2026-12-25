import 'dart:convert';

import 'package:common/modules.dart';
import 'package:common/src/app_variants/family/module/perm/perm.dart' show PermChannel;
import 'package:common/src/core/core.dart';
import 'package:common/src/features/api/domain/api.dart';
import 'package:common/src/features/onboard/domain/onboard.dart';
import 'package:common/src/features/payment/domain/payment.dart';
import 'package:common/src/features/plus/domain/gateway/gateway.dart';
import 'package:common/src/features/plus/domain/keypair/keypair.dart';
import 'package:common/src/features/plus/domain/lease/lease.dart';
import 'package:common/src/features/plus/domain/plus.dart';
import 'package:common/src/features/plus/domain/vpn/vpn.dart';
import 'package:common/src/platform/account/account.dart';
import 'package:common/src/platform/app/app.dart';
import 'package:common/src/platform/app/channel.pg.dart';
import 'package:common/src/platform/app/launch_context.dart';
import 'package:common/src/platform/app/start/start.dart';
import 'package:common/src/platform/perm/channel.pg.dart';
import 'package:common/src/platform/perm/perm.dart';
import 'package:common/src/platform/plus/plus.dart';
import 'package:common/src/platform/stage/stage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../features/plus/domain/gateway/fixtures.dart';
import '../../golden/fake_http.dart';

const _tag = '285d3487ac9';
const _gatewayId = 'sSYTK8M4BOzuFpEPo2QXEzTZ+TDT5XMOzhN2Xk7A5B4=';

/// Blokada's API for one account, which cannot be reached while [offline].
class _Api extends FakeHttpChannel {
  _Api(this.type);

  final String type;
  bool offline = true;
  int created = 0;

  @override
  String respond(String url, String method) {
    if (offline) throw Exception('no network');
    switch ('$method ${Uri.parse(url).path}') {
      case 'POST /v2/account':
        created++;
        return jsonEncode({'account': _account(type)});
      case 'GET /v2/account':
        return jsonEncode({'account': _account(type)});
      case 'GET /v2/device':
        return jsonEncode({
          'device_tag': _tag,
          'lists': <String>[],
          'retention': '24h',
          'paused': false,
          'paused_for': 0,
          'safe_search': false,
        });
      case 'GET /v3/list':
        return jsonEncode({'lists': []});
      case 'GET /v2/gateway':
        return fixtureGatewayEndpoint;
      case 'GET /v2/lease':
        return jsonEncode({
          'leases': [
            {
              'account_id': 'testaccount01',
              'public_key': 'mock-pk',
              'gateway_id': _gatewayId,
              'expires': '2099-01-01T00:00:00Z',
              'vip4': '10.0.0.2',
              'vip6': 'fd00::2',
              'alias': 'Pixel',
            },
          ],
        });
    }
    return super.respond(url, method);
  }
}

Map<String, dynamic> _account(String type) => {
  'id': 'testaccount01',
  'active_until': '2099-01-01T00:00:00Z',
  'active': true,
  'type': type,
};

class _Perms extends NoOpPermChannel {
  int reads = 0;

  @override
  Future<PrivateDnsState> getPrivateDnsState() async {
    reads++;
    return PrivateDnsState(
      kind: PrivateDnsStateKind.enabled,
      serverUrl: 'pixel-$_tag.cloud.blokada.org',
    );
  }

  @override
  Future<bool> doVpnEnabled() async => true;
}

class _Payments with PaymentChannel {
  bool fails = false;
  int inits = 0;

  @override
  Future<void> init(Marker m, String apiKey, String? accountId, bool verboseLogs) async {
    inits++;
    if (fails) throw Exception('no network');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) async =>
      invocation.memberName == #fetchActiveSubscriptions ? <StoreSubscription>[] : null;
}

/// Records what the app tells the VPN.
class _Vpn extends NoOpPlusChannel {
  final asked = <bool>[];

  @override
  Future<void> doSetVpnActive(bool active) async => asked.add(active);
}

class _App {
  final Modules modules;
  final _Api api;
  final _Payments payments;
  final _Vpn vpn;

  _App(this.modules, this.api, this.payments, this.vpn);

  AppStatus get status => Core.get<AppStore>().status;

  Future<void> comeBack() async {
    final stage = Core.get<StageStore>();
    await stage.setBackground(Markers.testing);
    await stage.setForeground(Markers.testing);
    await _settle();
  }
}

Future<void> _settle() => Future<void>.delayed(const Duration(milliseconds: 100));

/// A cold start as `main` does it, with everything that needs a phone replaced.
Future<_App> _coldStart({
  String type = 'cloud',
  bool firstStart = false,
  String? gateway,
  bool vpnRuns = false,
  bool adaptyFails = false,
}) async {
  await I18nService.loadTranslations();
  await Core.di.reset();
  final api = _Api(type);
  final payments = _Payments()..fails = adaptyFails;
  final vpn = _Vpn();

  final modules = Modules();
  Core.di.allowReassignment = true;
  Core.register<KeypairChannel>(vpn);
  await modules.create(ActScreenplay(ActScenario.test, Flavor.v6, PlatformType.android));
  Core.config.testing();
  Core.register<HttpChannel>(api);
  Core.register<PermChannel>(_Perms());
  Core.register<PaymentChannel>(payments);
  Core.register<VpnChannel>(vpn);
  Core.di.allowReassignment = false;

  final m = Markers.testing;
  // After `create`, because the app's own storage is what the modules hold.
  final storage = Core.get<PersistenceChannel>();
  Future<void> store(String key, Object value) =>
      storage.doSave(key, value is String ? value : jsonEncode(value), false, false);
  await Core.get<OnboardIntroValue>().change(m, 'first');
  if (!firstStart) {
    await store('account:jsonAccount', _account(type));
    await store('bootstrap:identity', {
      'accountId': 'testaccount01',
      'accountType': type,
      'activeUntil': '2099-01-01T00:00:00Z',
      'deviceTag': _tag,
      'updatedAt': '2026-01-01T00:00:00Z',
    });
  }
  if (gateway != null) await store('gateway:jsonSelectedGateway', gateway);
  // Read when the modules were created.
  if (vpnRuns) await Core.get<PlusEnabledValue>().change(m, true);

  await modules.start(m, launchContext: AppLaunchContext.foregroundInteractive);
  if (vpnRuns) await Core.get<VpnActor>().setActualStatus('activated', m);
  await modules.startForeground(m).timeout(const Duration(seconds: 10));
  await _settle();
  return _App(modules, api, payments, vpn);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('a start without a network', () {
    for (final (type, gateway) in [('cloud', null), ('plus', null), ('plus', _gatewayId)]) {
      final name = '$type${gateway == null ? '' : ' with a location'}';
      test('ends, and a return with a network activates ($name)', () async {
        final app = await _coldStart(type: type, gateway: gateway);

        expect(app.modules.foregroundStarted, isTrue);
        expect(app.status, AppStatus.deactivated);
        expect(app.payments.inits, 1);
        expect(Core.get<StageStore>().route.modal, isNull, reason: 'nothing pops up');

        app.api.offline = false;
        await app.comeBack();
        expect(app.status, AppStatus.activatedCloud);
        if (type == 'plus') {
          expect(Core.get<CurrentLeaseValue>().present?.gatewayId, _gatewayId);
          expect(Core.get<CurrentGatewayValue>().present?.publicKey, _gatewayId);
        }
      });
    }

    test('leaves a running VPN alone', () async {
      final app = await _coldStart(type: 'plus', gateway: _gatewayId, vpnRuns: true);
      expect(app.vpn.asked, isEmpty);
      expect(Core.get<PlusEnabledValue>().present, isTrue);
      expect(app.status, AppStatus.activatedPlus);

      await app.comeBack();
      expect(app.vpn.asked, isEmpty, reason: 'still offline');

      app.api.offline = false;
      await app.comeBack();
      expect(app.vpn.asked, isEmpty);
      expect(app.status, AppStatus.activatedPlus);
    });

    test('works without an account, and gets exactly one later', () async {
      final app = await _coldStart(firstStart: true);
      expect(app.status, AppStatus.deactivated);
      expect(app.payments.inits, 0);

      app.api.offline = false;
      await app.comeBack();
      expect(app.api.created, 1);
      expect(Core.get<AccountStore>().account?.id, 'testaccount01');
      expect(app.payments.inits, 1);
      expect(app.status, AppStatus.activatedCloud);
    });

    test('stays usable when protection is switched on while still offline', () async {
      final app = await _coldStart();
      await expectLater(Core.get<AppStartStore>().unpauseApp(Markers.testing), throwsException);
      expect(app.status, AppStatus.deactivated);

      app.api.offline = false;
      await app.comeBack();
      expect(app.status, AppStatus.activatedCloud);
    });

    test('tells everyone about a return that is still offline', () async {
      final app = await _coldStart();
      Core.config.accountRefreshCooldown = Duration.zero;
      final perms = Core.get<PermChannel>() as _Perms;
      perms.reads = 0;
      await app.comeBack();
      expect(perms.reads, greaterThan(0), reason: 'Private DNS is read again');
    });

    test('goes on when the payment library does not start', () async {
      final app = await _coldStart(adaptyFails: true);
      expect(app.status, AppStatus.deactivated);
      app.api.offline = false;
      await app.comeBack();
      expect(app.status, AppStatus.activatedCloud);
    });
  });
}
