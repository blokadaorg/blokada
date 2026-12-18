part of 'psk.dart';

/// Hands out the preshared key for the current device key on a gateway,
/// keeping one per device so lease renewals resend the same ciphertext.
class PskActor with Logging, Actor {
  late final _channel = Core.get<PskChannel>();
  late final _current = Core.get<CurrentPresharedKeyValue>();

  // A key made for a lease call that hasn't succeeded yet. Reused by the next
  // call for the same device and gateway instead of encapsulating again.
  PresharedKey? _pending;

  /// The stored key for [devicePublicKey] on [gateway], or null when there is
  /// none or it no longer matches what the gateway advertises.
  Future<PresharedKey?> stored(String devicePublicKey, Gateway gateway, Marker m) async {
    // fetch, not now: now waits for a first value that nothing else loads.
    final current = await _current.fetch(m);
    if (current == null || !current.matches(devicePublicKey, gateway)) {
      return null;
    }
    return current;
  }

  /// The key to send with a lease on [gatewayPublicKey]: the stored one when
  /// it still matches, otherwise a new one that is kept only once [save]d
  /// after the lease call succeeds, so a stored key is always one the api has.
  ///
  /// Without the [gateway]'s details (the gateway list isn't loaded) the
  /// stored key for this device and gateway is resent as is, since a renewal
  /// without it would drop the key on the gateway.
  ///
  /// Null when the gateway has no ML-KEM key, this platform cannot
  /// encapsulate, or encapsulation fails: the lease then goes without a key,
  /// so a broken key or platform never stops Plus from connecting.
  Future<PresharedKey?> forLease(
    String devicePublicKey,
    String gatewayPublicKey,
    Gateway? gateway,
    Marker m,
  ) async {
    return await log(m).trace("pskForLease", (m) async {
      if (gateway == null) {
        final current = await _current.fetch(m);
        if (current?.devicePublicKey == devicePublicKey &&
            current?.gatewayPublicKey == gatewayPublicKey) {
          return current;
        }
        return null;
      }

      final existing = await stored(devicePublicKey, gateway, m);
      if (existing != null) return existing;
      final pending = _pending;
      if (pending != null && pending.matches(devicePublicKey, gateway)) {
        return pending;
      }

      final mlkemKey = gateway.mlkemPublicKey;
      if (mlkemKey == null) {
        log(m).i("gateway has no ML-KEM key, no psk");
        return null;
      }

      try {
        final encapsulation = await _channel.doMlkemEncapsulate(base64Decode(mlkemKey));
        if (encapsulation == null) {
          log(m).i("platform has no ML-KEM, no psk");
          return null;
        }

        final psk = derivePsk(
          encapsulation.sharedSecret,
          base64Decode(devicePublicKey),
          base64Decode(gateway.publicKey),
        );
        final key = PresharedKey(
          devicePublicKey: devicePublicKey,
          gatewayPublicKey: gateway.publicKey,
          mlkemKeyHash: hashMlkemKey(mlkemKey),
          ciphertext: base64Encode(encapsulation.ciphertext),
          psk: base64Encode(psk),
        );
        log(m).i("new psk for gateway");
        _pending = key;
        return key;
      } catch (e) {
        log(m).w("could not make a psk, leasing without one: $e");
        return null;
      }
    });
  }

  /// Keeps [key] once the api has accepted the lease that carried it, so it
  /// is used for the tunnel and resent with later renewals.
  save(PresharedKey key, Marker m) async {
    await _current.change(m, key);
    _pending = null;
  }

  /// Drops the stored key for this device on this gateway after a lease was
  /// accepted without one: the gateway no longer has it, and a tunnel set up
  /// with it would fail its handshake.
  forget(String devicePublicKey, String gatewayPublicKey, Marker m) async {
    final current = await _current.fetch(m);
    if (current?.devicePublicKey == devicePublicKey &&
        current?.gatewayPublicKey == gatewayPublicKey) {
      await _current.change(m, null);
    }
  }
}
