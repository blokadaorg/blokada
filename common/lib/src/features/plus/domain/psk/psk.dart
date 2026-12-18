import 'dart:convert';
import 'dart:typed_data';

import 'package:common/src/core/core.dart';
import 'package:common/src/features/plus/domain/gateway/gateway.dart';
import 'package:crypto/crypto.dart';

part 'actor.dart';

/// A WireGuard preshared key for one device key on one gateway.
///
/// It exists because the tunnel's Curve25519 handshake alone could be broken
/// later from recorded traffic. The gateway publishes an ML-KEM-768 key, the
/// device encapsulates to it and sends only the [ciphertext] with its lease;
/// the gateway opens it and both sides derive the same [psk]. The fields that
/// bind it are kept so a stored key is never used for another device key,
/// gateway or gateway ML-KEM key.
class PresharedKey {
  final String devicePublicKey;
  final String gatewayPublicKey;
  final String mlkemKeyHash;
  final String ciphertext;
  final String psk;

  PresharedKey({
    required this.devicePublicKey,
    required this.gatewayPublicKey,
    required this.mlkemKeyHash,
    required this.ciphertext,
    required this.psk,
  });

  PresharedKey.fromJson(Map<String, dynamic> json)
    : devicePublicKey = json['devicePublicKey'],
      gatewayPublicKey = json['gatewayPublicKey'],
      mlkemKeyHash = json['mlkemKeyHash'],
      ciphertext = json['ciphertext'],
      psk = json['psk'];

  Map<String, dynamic> toJson() => {
    'devicePublicKey': devicePublicKey,
    'gatewayPublicKey': gatewayPublicKey,
    'mlkemKeyHash': mlkemKeyHash,
    'ciphertext': ciphertext,
    'psk': psk,
  };

  /// Whether this key belongs to [devicePublicKey] on [gateway] as it is
  /// advertised now. A gateway whose ML-KEM key changed can no longer open
  /// [ciphertext], so a stale key would make the handshake fail silently.
  bool matches(String devicePublicKey, Gateway gateway) {
    final key = gateway.mlkemPublicKey;
    return key != null &&
        this.devicePublicKey == devicePublicKey &&
        gatewayPublicKey == gateway.publicKey &&
        mlkemKeyHash == hashMlkemKey(key);
  }

  @override
  String toString() => 'PresharedKey{device: $devicePublicKey, gateway: $gatewayPublicKey}';
}

/// The result of encapsulating to a gateway's ML-KEM-768 key.
class MlkemEncapsulation {
  final Uint8List sharedSecret;
  final Uint8List ciphertext;

  MlkemEncapsulation({required this.sharedSecret, required this.ciphertext});
}

/// Native ML-KEM, since Dart has no vetted implementation. Returns null when
/// the platform has none (iOS before 26), and the device then leases without
/// a preshared key, as before.
@PlatformProvided()
mixin PskChannel {
  Future<MlkemEncapsulation?> doMlkemEncapsulate(Uint8List publicKey);
}

/// The device's preshared key, kept so renewals resend the same ciphertext
/// and the tunnel can be rebuilt without re-leasing. Secure storage, since
/// with it and recorded traffic the post-quantum layer is gone. One slot is
/// enough: a device has one lease and tunnel at a time, and switching gateway
/// re-leases with a new key anyway.
class CurrentPresharedKeyValue extends JsonPersistedValue<PresharedKey> {
  CurrentPresharedKeyValue() : super("plus:psk", secure: true);

  @override
  PresharedKey fromJson(dynamic json) => PresharedKey.fromJson(json);

  @override
  Map<String, dynamic> toJson(PresharedKey value) => value.toJson();
}

const _pskInfo = "blokada wg psk v1";

/// PSK = HKDF-SHA256(shared secret, no salt, info = "blokada wg psk v1" ||
/// device key || gateway key), 32 bytes. Must match the wireguard-operator's
/// derivation byte for byte; binding both WireGuard keys makes a ciphertext
/// copied onto another lease or gateway give a different key.
Uint8List derivePsk(List<int> sharedSecret, List<int> devicePublicKey, List<int> gatewayPublicKey) {
  // HKDF-Extract with an empty salt uses a block of zeros (RFC 5869).
  final prk = Hmac(sha256, List.filled(32, 0)).convert(sharedSecret).bytes;
  final info = [...utf8.encode(_pskInfo), ...devicePublicKey, ...gatewayPublicKey];
  // One HKDF-Expand block is exactly the 32 bytes WireGuard needs.
  final okm = Hmac(sha256, prk).convert([...info, 1]).bytes;
  return Uint8List.fromList(okm);
}

/// Identifies the gateway's ML-KEM key a stored key was made for, to notice
/// a rotated key. A hash keeps the stored record small (the key is 1184
/// bytes) and the stored key never needs the ML-KEM key itself.
String hashMlkemKey(String base64Key) => sha256.convert(base64Decode(base64Key)).toString();

/// Wires the preshared key pieces into the Plus module; the platform side
/// (PskChannel) is registered by the platform's Plus module.
class PskModule with Module {
  @override
  onCreateModule() async {
    await register(CurrentPresharedKeyValue());
    await register(PskActor());
  }
}
