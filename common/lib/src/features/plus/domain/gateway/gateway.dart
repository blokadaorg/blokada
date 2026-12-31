import 'dart:convert';

import 'package:common/src/features/api/domain/api.dart';
import 'package:common/src/core/core.dart';
import 'package:common/src/platform/account/account.dart';
import 'package:common/src/platform/stage/channel.pg.dart';
import 'package:common/src/platform/stage/stage.dart';
import 'package:common/src/util/cooldown.dart';
import 'package:dartx/dartx.dart';

part 'actor.dart';
part 'api.dart';

class Gateway {
  final String publicKey;
  final String region;
  final String location;
  final int resourceUsagePercent;
  final String ipv4;
  final String ipv6;
  final int port;
  final String? country;

  /// Base64 ML-KEM-768 public key for WireGuard preshared keys, or null when
  /// the gateway doesn't offer them yet.
  final String? mlkemPublicKey;

  Gateway(this.publicKey, this.region, this.location, this.resourceUsagePercent,
      this.ipv4, this.ipv6, this.port, this.country,
      {this.mlkemPublicKey});

  // Location with capitalized each word
  String get niceName => location
      .split("-")
      .map((it) => it[0].toUpperCase() + it.substring(1))
      .join(" ");

  /// The country's flag emoji, or null when the country is missing or invalid.
  String? get flag => countryFlag(country);

  @override
  String toString() {
    return "Gateway(publicKey: $publicKey, region: $region, location: $location, "
        "resourceUsagePercent: $resourceUsagePercent, ipv4: $ipv4, ipv6: $ipv6, "
        "port: $port, country: $country)";
  }
}

typedef GatewayId = String;

/// The list of gateways could not be loaded yet, for example without a network.
/// It says nothing about the chosen one, so unlike an unknown gateway it is no
/// reason to drop the current lease or a running VPN.
class GatewaysNotLoadedException implements Exception {}

class CurrentGatewayIdValue extends StringPersistedValue {
  CurrentGatewayIdValue() : super("gateway:jsonSelectedGateway");
}

class CurrentGatewayValue extends NullableAsyncValue<Gateway> {
  CurrentGatewayValue() : super(sensitive: true);
}

class GatewaysValue extends NullableAsyncValue<List<Gateway>> {
  GatewaysValue() : super(sensitive: true);
}

@PlatformProvided()
mixin GatewayChannel {
  Future<void> doGatewaysChanged(List<Gateway> gateways);
  Future<void> doSelectedGatewayChanged(GatewayId? publicKey);
}

class GatewayModule with Module {
  @override
  onCreateModule() async {
    await register(GatewayApi());
    await register(CurrentGatewayIdValue());
    await register(CurrentGatewayValue());
    await register(GatewaysValue());
    await register(GatewayActor());
  }
}

/// Maps an ISO 3166-1 alpha-2 code ("SE") to its flag emoji, built from the
/// two regional indicator symbols. Returns null for anything else.
String? countryFlag(String? isoCode) {
  final code = isoCode?.trim().toUpperCase();
  if (code == null || !RegExp(r'^[A-Z]{2}$').hasMatch(code)) return null;
  const regionalIndicatorA = 0x1F1E6;
  return String.fromCharCodes(
      code.codeUnits.map((c) => regionalIndicatorA + c - 'A'.codeUnitAt(0)));
}
