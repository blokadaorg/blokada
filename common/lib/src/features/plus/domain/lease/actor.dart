part of 'lease.dart';

class LeaseActor with Logging, Actor, Cooldown {
  late final _channel = Core.get<LeaseChannel>();
  late final _api = Core.get<LeaseApi>();
  late final _publicKey = Core.get<PublicKeyProvidedValue>();
  late final _gateway = Core.get<GatewayActor>();
  late final _currentLease = Core.get<CurrentLeaseValue>();
  late final _leases = Core.get<LeasesValue>();
  late final _gateways = Core.get<GatewaysValue>();
  late final _psk = Core.get<PskActor>();

  late final _stage = Core.get<StageStore>();
  late final _account = Core.get<AccountStore>();
  late final _device = Core.get<DeviceStore>();

  DateTime lastRefresh = DateTime(0);

  /// Whether the leases still have to be fetched for the first time, or the last
  /// fetch failed. A return to the app then fetches without the cooldown.
  bool _isMissing = true;

  @override
  onStart(Marker m) async {
    _stage.addOnValue(routeChanged, onRouteChanged);

    _currentLease.onChange.listen((_) {
      _channel.doCurrentLeaseChanged(_currentLease.present);
    });
  }

  fetch(Marker m, {bool noRetry = false}) async {
    return await log(m).trace("fetch", (m) async {
      _isMissing = true;
      final leases = await _api.getLeases(m, noRetry: noRetry);
      var mappedLeases = leases.map((it) => it.toLease).toList();
      _channel.doLeasesChanged(mappedLeases);
      await _leases.change(m, mappedLeases);

      // Find and verify current lease
      final keypairPk = await _publicKey.now();
      final current = _findCurrentLease(keypairPk);
      await _currentLease.change(m, current);
      if (current != null) {
        try {
          await _selectGateway(current.gatewayId, m);

          // Put current lease on top of the list (for UI)
          mappedLeases.removeWhere((it) => it.publicKey == current.publicKey);
          mappedLeases.insert(0, current);
          await _leases.change(m, mappedLeases);
        } on GatewaysNotLoadedException {
          // Says nothing about the lease: dropping it would stop a running VPN.
          rethrow;
        } on Exception catch (e) {
          log(m).w("current lease for unknown gateway, setting to null");
          log(m).w("gateway returned: $e");
          await _currentLease.change(m, null);
        }
      } else {
        await _gateway.selectGateway(null, m);
        log(m).i("current lease no longer available");
      }
      markCooldown();
      _isMissing = false;
    });
  }

  /// Loads the gateways first if an earlier try, such as the one on a start
  /// without a network, got none.
  Future<void> _selectGateway(GatewayId id, Marker m) async {
    try {
      await _gateway.selectGateway(id, m);
    } on GatewaysNotLoadedException {
      await _gateway.fetch(m);
      await _gateway.selectGateway(id, m);
    }
  }

  /// Leases [gatewayId] for the current keypair. Posting again for a gateway
  /// that is already leased renews it, which is also how an older lease gets
  /// a preshared key. The ciphertext goes along whenever there is one, or a
  /// renewal would drop the gateway's preshared key.
  newLease(GatewayId gatewayId, Marker m) async {
    return await log(m).trace("newLease", (m) async {
      final keypairPk = await _publicKey.now();
      final deviceAlias = _device.deviceAlias;
      // present, not now: an unloaded list must not stall leasing. PskActor
      // then resends the stored key for this gateway.
      final gateway = _gateways.present
          ?.firstWhereOrNull((it) => it.publicKey == gatewayId);
      final psk = await _psk.forLease(keypairPk, gatewayId, gateway, m);

      try {
        await _api.postLease(m, deviceAlias, keypairPk, gatewayId,
            pskCiphertext: psk?.ciphertext);
        await _keepOrForget(psk, keypairPk, gatewayId, m);
        await fetch(m);
        if (_currentLease.present == null) {
          throw NoCurrentLeaseException();
        }
      } on TooManyLeasesException catch (e) {
        // Too many leases, try to remove one with the alias of current device
        // and the public key of current device
        try {
          final lease = _leases.present!.firstWhere(
              (it) => it.alias == deviceAlias && it.publicKey == keypairPk);
          await _api.deleteLease(
            JsonLeasePayload(
              publicKey: lease.publicKey,
              gatewayId: lease.gatewayId,
            ),
            m,
          );
          await _api.postLease(m, deviceAlias, keypairPk, gatewayId,
              pskCiphertext: psk?.ciphertext);
          await _keepOrForget(psk, keypairPk, gatewayId, m);
          await fetch(m);
          if (_currentLease.present == null) {
            throw NoCurrentLeaseException();
          }
          log(m).i("deleted existing lease for current device alias");
        } catch (_) {
          // Rethrow the initial exception for clarity
          throw e;
        }
      }
    });
  }

  // Called once the api accepted the lease: it now holds exactly the key that
  // was sent, or none.
  _keepOrForget(PresharedKey? psk, String keypairPk, GatewayId gatewayId,
      Marker m) async {
    if (psk != null) {
      await _psk.save(psk, m);
    } else {
      await _psk.forget(keypairPk, gatewayId, m);
    }
  }

  deleteLease(Lease lease, Marker m) async {
    return await log(m).trace("deleteLease", (m) async {
      await _api.deleteLease(
        JsonLeasePayload(
          publicKey: lease.publicKey,
          gatewayId: lease.gatewayId,
        ),
        m,
      );
      await fetch(m);
    });
  }

  deleteLeaseById(String leasePublicKey, Marker m) async {
    return await log(m).trace("deleteLeaseById", (m) async {
      final lease =
          _leases.present!.firstWhere((it) => it.publicKey == leasePublicKey);
      return deleteLease(lease, m);
    });
  }

  onRouteChanged(StageRouteState route, Marker m) async {
    if (_account.type != AccountType.plus) return;

    // Case one: refresh when entering the Settings tab (to see devices)
    if (route.isBecameTab(StageTab.settings) &&
        isCooledDown(Core.config.plusLeaseRefreshCooldown)) {
      return await log(m).trace("fetchLeasesSettings", (m) async {
        await _refresh(m);
      });
    }

    // Case two: refresh when entering foreground but not too often
    if (!route.isBecameForeground()) return;
    if (!_isMissing && !isCooledDown(Core.config.plusLeaseRefreshCooldown)) return;

    return await log(m).trace("fetchLeases", (m) async {
      await _refresh(m);
    });
  }

  /// A failure is only logged, the next return tries again. Thrown, it would
  /// keep the route from everyone who listens after this.
  Future<void> _refresh(Marker m) async {
    try {
      await fetch(m);
    } catch (e, s) {
      log(m).e(msg: "Failed refreshing the leases", err: e, stack: s);
    }
  }

  Lease? _findCurrentLease(String keypairPk) {
    return _leases.present?.firstWhereOrNull((it) => it.publicKey == keypairPk);
  }
}
