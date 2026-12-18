import 'dart:convert';
import 'dart:typed_data';

import 'package:common/src/core/core.dart';
import 'package:common/src/features/plus/domain/gateway/gateway.dart';
import 'package:common/src/features/plus/domain/lease/lease.dart';
import 'package:common/src/features/plus/domain/psk/psk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/annotations.dart';
import 'package:mockito/mockito.dart';

import '../../../../tools.dart';

@GenerateNiceMocks([MockSpec<PskChannel>(), MockSpec<Persistence>()])
import 'psk_test.mocks.dart';

final _device = base64Encode(List.filled(32, 2));
final _gatewayKey = base64Encode(List.filled(32, 3));
final _mlkemKey = base64Encode(List.filled(1184, 7));

Gateway _gateway({String? mlkem}) => Gateway(
  _gatewayKey,
  'europe-west1',
  'frankfurt',
  10,
  '10.0.0.1',
  '::1',
  51820,
  'DE',
  mlkemPublicKey: mlkem,
);

MlkemEncapsulation _encapsulation() => MlkemEncapsulation(
  sharedSecret: Uint8List.fromList(List.filled(32, 1)),
  ciphertext: Uint8List.fromList(List.filled(1088, 9)),
);

void main() {
  test("derivePsk matches the operator's test vector", () {
    final psk = derivePsk(List.filled(32, 1), List.filled(32, 2), List.filled(32, 3));
    expect(
      psk.map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
      "9bbd92ff178fc0ba65f03b931cde89ab2aa83a221c1c5750e4491b675392a0e9",
    );
  });

  group("PskActor", () {
    late MockPskChannel channel;
    late CurrentPresharedKeyValue current;

    // withTrace resets the registry, so each test registers inside it.
    void register() {
      Core.register<Persistence>(MockPersistence(), tag: Persistence.secure);
      channel = MockPskChannel();
      Core.register<PskChannel>(channel);
      current = CurrentPresharedKeyValue();
      Core.register<CurrentPresharedKeyValue>(current);
    }

    test("no ML-KEM key on the gateway gives no psk", () async {
      await withTrace((m) async {
        register();
        final psk = await PskActor().forLease(_device, _gatewayKey, _gateway(), m);
        expect(psk, null);
        verifyNever(channel.doMlkemEncapsulate(any));
      });
    });

    test("a platform without ML-KEM gives no psk", () async {
      await withTrace((m) async {
        register();
        when(channel.doMlkemEncapsulate(any)).thenAnswer((_) async => null);
        final psk = await PskActor().forLease(_device, _gatewayKey, _gateway(mlkem: _mlkemKey), m);
        expect(psk, null);
      });
    });

    test("a new key is kept only after save and reused", () async {
      await withTrace((m) async {
        register();
        when(channel.doMlkemEncapsulate(any)).thenAnswer((_) async => _encapsulation());
        final subject = PskActor();
        final gateway = _gateway(mlkem: _mlkemKey);

        final psk = await subject.forLease(_device, _gatewayKey, gateway, m);
        expect(
          psk!.psk,
          base64Encode(derivePsk(List.filled(32, 1), List.filled(32, 2), List.filled(32, 3))),
        );
        expect(base64Decode(psk.ciphertext).length, 1088);
        expect(await subject.stored(_device, gateway, m), null);

        // A retry before the lease call succeeds sends the same ciphertext.
        final again = await subject.forLease(_device, _gatewayKey, gateway, m);
        expect(again!.ciphertext, psk.ciphertext);
        verify(channel.doMlkemEncapsulate(any)).called(1);

        await subject.save(psk, m);
        expect((await subject.stored(_device, gateway, m))!.psk, psk.psk);
      });
    });

    test("an encapsulation error or a bad ML-KEM key gives no psk", () async {
      await withTrace((m) async {
        register();
        when(channel.doMlkemEncapsulate(any)).thenThrow(Exception("bad key"));
        expect(
          await PskActor().forLease(_device, _gatewayKey, _gateway(mlkem: _mlkemKey), m),
          null,
        );
        expect(
          await PskActor().forLease(_device, _gatewayKey, _gateway(mlkem: "not base64!"), m),
          null,
        );
      });
    });

    test("without gateway details the stored key is resent, and forget drops it", () async {
      await withTrace((m) async {
        register();
        when(channel.doMlkemEncapsulate(any)).thenAnswer((_) async => _encapsulation());
        final subject = PskActor();
        final psk = await subject.forLease(_device, _gatewayKey, _gateway(mlkem: _mlkemKey), m);
        await subject.save(psk!, m);

        final resent = await subject.forLease(_device, _gatewayKey, null, m);
        expect(resent!.ciphertext, psk.ciphertext);
        expect(await subject.forLease(_device, base64Encode(List.filled(32, 4)), null, m), null);

        await subject.forget(_device, base64Encode(List.filled(32, 4)), m);
        expect(await subject.stored(_device, _gateway(mlkem: _mlkemKey), m), isNotNull);
        await subject.forget(_device, _gatewayKey, m);
        expect(await subject.stored(_device, _gateway(mlkem: _mlkemKey), m), null);
      });
    });

    test("a stored key is not used for another device or ML-KEM key", () async {
      await withTrace((m) async {
        register();
        when(channel.doMlkemEncapsulate(any)).thenAnswer((_) async => _encapsulation());
        final subject = PskActor();
        final psk = await subject.forLease(_device, _gatewayKey, _gateway(mlkem: _mlkemKey), m);
        await subject.save(psk!, m);

        final rotated = base64Encode(List.filled(1184, 8));
        expect(await subject.stored(_device, _gateway(mlkem: rotated), m), null);
        expect(await subject.stored(_gatewayKey, _gateway(mlkem: _mlkemKey), m), null);
        expect(await subject.stored(_device, _gateway(), m), null);
      });
    });
  });

  test("lease payload sends the ciphertext only when there is one", () {
    final without = JsonLeasePayload(publicKey: 'pk', gatewayId: 'gw').toJson();
    expect(without.containsKey('psk_ciphertext'), false);
    final with_ = JsonLeasePayload(publicKey: 'pk', gatewayId: 'gw', pskCiphertext: 'ct').toJson();
    expect(with_['psk_ciphertext'], 'ct');
  });

  test("gateway json carries the ML-KEM key", () {
    final gateway = JsonGateway.fromJson({
      'public_key': _gatewayKey,
      'region': 'europe-west1',
      'location': 'frankfurt',
      'resource_usage_percent': 10,
      'ipv4': '10.0.0.1',
      'ipv6': '::1',
      'port': 51820,
      'mlkem_public_key': _mlkemKey,
    }).toGateway;
    expect(gateway.mlkemPublicKey, _mlkemKey);
  });
}
