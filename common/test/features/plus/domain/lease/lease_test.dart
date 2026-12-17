import 'package:common/src/features/env/domain/env.dart';
import 'package:common/src/features/notification/domain/notification.dart';
import 'package:common/src/core/core.dart';
import 'package:common/src/platform/account/account.dart';
import 'package:common/src/platform/device/device.dart';
import 'package:common/src/platform/stage/stage.dart';
import 'package:common/src/features/plus/domain/gateway/gateway.dart';
import 'package:common/src/features/plus/domain/keypair/keypair.dart';
import 'package:common/src/features/plus/domain/lease/lease.dart';
import 'package:common/src/features/plus/domain/psk/psk.dart';
import 'package:common/src/features/plus/domain/plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/annotations.dart';
import 'package:mockito/mockito.dart';

import '../../../../tools.dart';
import '../fixtures.dart';
import 'fixtures.dart';
@GenerateNiceMocks([
  MockSpec<LeaseActor>(),
  MockSpec<LeaseChannel>(),
  MockSpec<LeaseApi>(),
  MockSpec<GatewayActor>(),
  MockSpec<KeypairActor>(),
  MockSpec<PlusActor>(),
  MockSpec<StageStore>(),
  MockSpec<EnvActor>(),
  MockSpec<AccountStore>(),
  MockSpec<CurrentKeypairValue>(),
  MockSpec<Persistence>(),
  MockSpec<DeviceStore>(),
  MockSpec<PskActor>(),
])
import 'lease_test.mocks.dart';

void main() {
  group("store", () {
    test("fetch", () async {
      await withTrace((m) async {
        Core.register<Persistence>(MockPersistence(), tag: Persistence.secure);

        Core.register<StageStore>(MockStageStore());
        Core.register<PlusActor>(MockPlusActor());

        final ops = MockLeaseChannel();
        Core.register<LeaseChannel>(ops);

        final json = MockLeaseApi();
        when(json.getLeases(any))
            .thenAnswer((_) => Future.value(fixtureLeaseEntries));
        Core.register<LeaseApi>(json);

        final keypair = CurrentKeypairValue();
        keypair.change(m, Fixtures.keypair);
        Core.register<CurrentKeypairValue>(keypair);

        final pk = PublicKeyProvidedValue();
        pk.change(m, Fixtures.keypair.publicKey);
        Core.register(pk);

        final gateway = MockGatewayActor();
        Core.register<GatewayActor>(gateway);

        final currentLease = CurrentLeaseValue();
        Core.register(currentLease);

        final leases = LeasesValue();
        Core.register(leases);

        final subject = LeaseActor();
        expect(leases.present, null);
        verifyNever(gateway.selectGateway(any, any));

        await subject.fetch(m);
        expect(leases.present!.length, 3);
        expect(leases.present!.first.alias, "Solar quokka");
        expect(currentLease.present, null);
        verify(gateway.selectGateway(any, m)).called(1);
      });
    });

    test("fetchWithCurrentLease", () async {
      await withTrace((m) async {
        Core.register<StageStore>(MockStageStore());

        final ops = MockLeaseChannel();
        Core.register<LeaseChannel>(ops);

        final json = MockLeaseApi();
        when(json.getLeases(any))
            .thenAnswer((_) => Future.value(fixtureLeaseEntries));
        Core.register<LeaseApi>(json);

        Core.register<Persistence>(MockPersistence(), tag: Persistence.secure);
        final keypair = CurrentKeypairValue();
        await keypair.change(
            m,
            Keypair(
                publicKey: "6fJ02Kot2groEpWk5c2onSHm0as3K2GJ2ljE9f70TFk=",
                privateKey: "sk"));
        Core.register<CurrentKeypairValue>(keypair);

        final pk = PublicKeyProvidedValue();
        pk.change(m, "6fJ02Kot2groEpWk5c2onSHm0as3K2GJ2ljE9f70TFk=");
        Core.register(pk);

        final gateway = MockGatewayActor();
        Core.register<GatewayActor>(gateway);

        final currentLease = CurrentLeaseValue();
        Core.register(currentLease);

        final leases = LeasesValue();
        Core.register(leases);

        final subject = LeaseActor();
        expect(leases.present, null);
        verifyNever(gateway.selectGateway(any, any));

        await subject.fetch(m);
        expect(currentLease.present, isNotNull);
        expect(currentLease.present!.alias, "Solar quokka");
        verify(gateway.selectGateway(
                "sSYTK8M4BOzuFpEPo2QXEzTZ+TDT5XMOzhN2Xk7A5B4=", m))
            .called(1);
      });
    });

    test("newLease", () async {
      await withTrace((m) async {
        Core.register<StageStore>(MockStageStore());

        final device = MockDeviceStore();
        when(device.deviceAlias).thenReturn("Solar quokka");
        Core.register<DeviceStore>(device);

        final ops = MockLeaseChannel();
        Core.register<LeaseChannel>(ops);

        final json = MockLeaseApi();
        when(json.getLeases(any))
            .thenAnswer((_) => Future.value(fixtureLeaseEntries));
        Core.register<LeaseApi>(json);

        Core.register<Persistence>(MockPersistence(), tag: Persistence.secure);
        final keypair = CurrentKeypairValue();
        await keypair.change(
            m,
            Keypair(
                publicKey: "6fJ02Kot2groEpWk5c2onSHm0as3K2GJ2ljE9f70TFk=",
                privateKey: "sk"));
        Core.register<CurrentKeypairValue>(keypair);

        final pk = PublicKeyProvidedValue();
        pk.change(m, "6fJ02Kot2groEpWk5c2onSHm0as3K2GJ2ljE9f70TFk=");
        Core.register(pk);

        final currentLease = CurrentLeaseValue();
        Core.register(currentLease);

        final leases = LeasesValue();
        Core.register(leases);

        final gateway = MockGatewayActor();
        Core.register<GatewayActor>(gateway);
        Core.register(GatewaysValue());
        Core.register<PskActor>(MockPskActor());

        // No leases at first
        final subject = LeaseActor();
        expect(leases.present, null);

        // After posting, it should fetch leases (and we have a matching one in fixtures)
        await subject.newLease(
            "sSYTK8M4BOzuFpEPo2QXEzTZ+TDT5XMOzhN2Xk7A5B4=", m);
        verify(json.postLease(any, any, any, any)).called(1);
        expect(currentLease.present, isNotNull);
        expect(currentLease.present!.alias, "Solar quokka");
      });
    });

    group("newLease preshared key", () {
      const gatewayId = "sSYTK8M4BOzuFpEPo2QXEzTZ+TDT5XMOzhN2Xk7A5B4=";
      const devicePk = "6fJ02Kot2groEpWk5c2onSHm0as3K2GJ2ljE9f70TFk=";
      final key = PresharedKey(
        devicePublicKey: devicePk,
        gatewayPublicKey: gatewayId,
        mlkemKeyHash: "hash",
        ciphertext: "ct",
        psk: "psk",
      );

      Future<(LeaseActor, MockLeaseApi, MockPskActor, LeasesValue)> setup(
        Marker m,
        PresharedKey? psk,
      ) async {
        Core.register<StageStore>(MockStageStore());
        final device = MockDeviceStore();
        when(device.deviceAlias).thenReturn("Solar quokka");
        Core.register<DeviceStore>(device);
        Core.register<LeaseChannel>(MockLeaseChannel());
        final json = MockLeaseApi();
        when(json.getLeases(any)).thenAnswer((_) => Future.value(fixtureLeaseEntries));
        Core.register<LeaseApi>(json);
        Core.register<Persistence>(MockPersistence(), tag: Persistence.secure);
        final pk = PublicKeyProvidedValue();
        pk.change(m, devicePk);
        Core.register(pk);
        Core.register(CurrentLeaseValue());
        final leases = LeasesValue();
        Core.register(leases);
        Core.register<GatewayActor>(MockGatewayActor());
        Core.register(GatewaysValue());
        final pskActor = MockPskActor();
        when(pskActor.forLease(any, any, any, any)).thenAnswer((_) async => psk);
        Core.register<PskActor>(pskActor);
        return (LeaseActor(), json, pskActor, leases);
      }

      List<dynamic> sentCiphertexts(MockLeaseApi json) => verify(
        json.postLease(any, any, any, any, pskCiphertext: captureAnyNamed('pskCiphertext')),
      ).captured;

      test("sends the ciphertext and keeps the key after the post", () async {
        await withTrace((m) async {
          final (subject, json, psk, _) = await setup(m, key);
          await subject.newLease(gatewayId, m);
          expect(sentCiphertexts(json), ["ct"]);
          verify(psk.save(key, any)).called(1);
          verifyNever(psk.forget(any, any, any));
        });
      });

      test("does not keep the key when the post fails", () async {
        await withTrace((m) async {
          final (subject, json, psk, _) = await setup(m, key);
          when(
            json.postLease(any, any, any, any, pskCiphertext: anyNamed('pskCiphertext')),
          ).thenThrow(Exception("api down"));
          await expectLater(subject.newLease(gatewayId, m), throwsException);
          verifyNever(psk.save(any, any));
          verifyNever(psk.forget(any, any, any));
        });
      });

      test("resends the same ciphertext after too many leases", () async {
        await withTrace((m) async {
          final (subject, json, psk, leases) = await setup(m, key);
          await leases.change(m, fixtureLeaseEntries.map((it) => it.toLease).toList());
          var calls = 0;
          when(
            json.postLease(any, any, any, any, pskCiphertext: anyNamed('pskCiphertext')),
          ).thenAnswer((_) async {
            if (calls++ == 0) throw TooManyLeasesException();
            return fixtureLeaseEntries.first;
          });
          await subject.newLease(gatewayId, m);
          expect(sentCiphertexts(json), ["ct", "ct"]);
          verify(psk.save(key, any)).called(1);
        });
      });

      test("a lease without a key drops the stored one", () async {
        await withTrace((m) async {
          final (subject, json, psk, _) = await setup(m, null);
          await subject.newLease(gatewayId, m);
          expect(sentCiphertexts(json), [null]);
          verify(psk.forget(devicePk, gatewayId, any)).called(1);
          verifyNever(psk.save(any, any));
        });
      });
    });

    test("deleteLease", () async {
      await withTrace((m) async {
        Core.register<StageStore>(MockStageStore());

        final ops = MockLeaseChannel();
        Core.register<LeaseChannel>(ops);

        final json = MockLeaseApi();
        when(json.getLeases(any))
            .thenAnswer((_) => Future.value(fixtureLeaseEntries));
        Core.register<LeaseApi>(json);

        Core.register<Persistence>(MockPersistence(), tag: Persistence.secure);
        final keypair = CurrentKeypairValue();
        await keypair.change(
            m,
            Keypair(
                publicKey: "6fJ02Kot2groEpWk5c2onSHm0as3K2GJ2ljE9f70TFk=",
                privateKey: "sk"));
        Core.register<CurrentKeypairValue>(keypair);

        final pk = PublicKeyProvidedValue();
        pk.change(m, "6fJ02Kot2groEpWk5c2onSHm0as3K2GJ2ljE9f70TFk=");
        Core.register(pk);

        Core.register(CurrentLeaseValue());

        final leases = LeasesValue();
        Core.register(leases);

        final gateway = MockGatewayActor();
        Core.register<GatewayActor>(gateway);

        final subject = LeaseActor();
        await subject.deleteLease(fixtureLeaseEntries.first.toLease, m);
        verify(json.deleteLease(any, any)).called(1);
      });
    });
  });

  group("storeErrors", () {
    // test("newLeasePostFailing", () async {
    //   await withTrace((m) async {
    //     Core.register<StageStore>(MockStageStore());
    //
    //     final ops = MockLeaseChannel();
    //     Core.register<LeaseChannel>(ops);
    //
    //     final json = MockLeaseApi();
    //     when(json.postLease(any, any)).thenThrow(Exception("post failing"));
    //     Core.register<LeaseApi>(json);
    //
    //     final keypair = MockKeypairActor();
    //     when(keypair.currentDevicePublicKey)
    //         .thenReturn("6fJ02Kot2groEpWk5c2onSHm0as3K2GJ2ljE9f70TFk=");
    //     Core.register<KeypairActor>(keypair);
    //
    //     final gateway = MockGatewayActor();
    //     Core.register<GatewayActor>(gateway);
    //
    //     final subject = LeaseActor();
    //
    //     await expectLater(
    //       subject.newLease("sSYTK8M4BOzuFpEPo2QXEzTZ+TDT5XMOzhN2Xk7A5B4=", m),
    //       throwsException,
    //     );
    //   });
    // });
    //
    // test("newLeaseButNoMatchingLeaseReturned", () async {
    //   await withTrace((m) async {
    //     Core.register<StageStore>(MockStageStore());
    //     Core.register<PlusActor>(MockPlusActor());
    //
    //     final ops = MockLeaseChannel();
    //     Core.register<LeaseChannel>(ops);
    //
    //     final json = MockLeaseApi();
    //     when(json.getLeases(any))
    //         .thenAnswer((_) => Future.value(fixtureLeaseEntries));
    //     Core.register<LeaseApi>(json);
    //
    //     final keypair = MockKeypairActor();
    //     when(keypair.currentDevicePublicKey)
    //         .thenReturn("no lease for this key");
    //     Core.register<KeypairActor>(keypair);
    //
    //     final gateway = MockGatewayActor();
    //     Core.register<GatewayActor>(gateway);
    //
    //     final subject = LeaseActor();
    //
    //     await expectLater(
    //       subject.newLease("sSYTK8M4BOzuFpEPo2QXEzTZ+TDT5XMOzhN2Xk7A5B4=", m),
    //       throwsA(isA<NoCurrentLeaseException>()),
    //     );
    //   });
    // });
    //
    // test("newLeaseButTooManyLeases", () async {
    //   await withTrace((m) async {
    //     Core.register<StageStore>(MockStageStore());
    //
    //     final ops = MockLeaseChannel();
    //     Core.register<LeaseChannel>(ops);
    //
    //     final json = MockLeaseApi();
    //     when(json.postLease(any, any)).thenThrow(TooManyLeasesException());
    //     when(json.getLeases(any))
    //         .thenAnswer((_) => Future.value(fixtureLeaseEntries));
    //     Core.register<LeaseApi>(json);
    //
    //     final env = MockEnvActor();
    //     when(env.deviceName).thenReturn("Solar quokka");
    //     Core.register<EnvActor>(env);
    //
    //     final keypair = MockKeypairActor();
    //     when(keypair.currentDevicePublicKey)
    //         .thenReturn("6fJ02Kot2groEpWk5c2onSHm0as3K2GJ2ljE9f70TFk=");
    //     Core.register<KeypairActor>(keypair);
    //
    //     final gateway = MockGatewayActor();
    //     Core.register<GatewayActor>(gateway);
    //
    //     final subject = LeaseActor();
    //     await subject.fetch(m);
    //
    //     await expectLater(
    //       subject.newLease("hO25cJ88KQ8uQZ0Tn71ibz7wUbnvFecmHWgqXzr7IAc=", m),
    //       throwsA(isA<TooManyLeasesException>()),
    //     );
    //
    //     // No attempt to delete lease anymore
    //     verify(json.postLease(any, any, any, any)).called(1);
    //   });
    // });

    test("deleteLeasePostFailing", () async {
      await withTrace((m) async {
        Core.register<StageStore>(MockStageStore());
        Core.register<PlusActor>(MockPlusActor());

        final ops = MockLeaseChannel();
        Core.register<LeaseChannel>(ops);

        final json = MockLeaseApi();
        when(json.getLeases(any))
            .thenAnswer((_) => Future.value(fixtureLeaseEntries));
        when(json.deleteLease(any, any)).thenThrow(Exception("delete failing"));
        Core.register<LeaseApi>(json);

        final env = MockEnvActor();
        Core.register<EnvActor>(env);

        final gateway = MockGatewayActor();
        Core.register<GatewayActor>(gateway);

        final pk = PublicKeyProvidedValue();
        pk.change(m, Fixtures.keypair.publicKey);
        Core.register(pk);

        Core.register(CurrentLeaseValue());

        final leases = LeasesValue();
        Core.register(leases);

        final subject = LeaseActor();
        await subject.fetch(m);

        await expectLater(
          subject.deleteLease(fixtureLeaseEntries.first.toLease, m),
          throwsException,
        );

        verify(json.deleteLease(any, any)).called(1);
      });
    });

    test("willRefreshWhenNeeded", () async {
      await withTrace((m) async {
        final ops = MockLeaseChannel();
        Core.register<LeaseChannel>(ops);
        Core.register<PlusActor>(MockPlusActor());

        final json = MockLeaseApi();
        when(json.getLeases(any))
            .thenAnswer((_) => Future.value(fixtureLeaseEntries));
        Core.register<LeaseApi>(json);

        final gateway = MockGatewayActor();
        Core.register<GatewayActor>(gateway);

        final account = MockAccountStore();
        when(account.type).thenReturn(AccountType.plus);
        Core.register<AccountStore>(account);

        final route = StageRouteState.init().newTab(StageTab.home);
        final stage = MockStageStore();
        when(stage.route).thenReturn(route);
        Core.register<StageStore>(stage);

        final pk = PublicKeyProvidedValue();
        pk.change(m, Fixtures.keypair.publicKey);
        Core.register(pk);

        Core.register(CurrentLeaseValue());

        final leases = LeasesValue();
        Core.register(leases);

        final subject = LeaseActor();
        verifyNever(json.getLeases(any));

        await subject.onRouteChanged(route, m);
        verify(json.getLeases(any));

        // Should not fetch lease if not Plus account
        when(account.type).thenReturn(AccountType.cloud);
        await subject.onRouteChanged(route, m);
        verifyNever(json.getLeases(any));
      });
    });
  });
}
