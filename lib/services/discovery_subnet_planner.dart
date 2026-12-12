import 'dart:io';
import 'dart:typed_data';

class DiscoverySubnetTarget {
  const DiscoverySubnetTarget({
    required this.interfaceName,
    required this.localAddress,
    required this.prefixLength,
  });

  final String interfaceName;
  final InternetAddress localAddress;
  final int prefixLength;

  InternetAddress get subnetMask {
    final mask = (0xffffffff << (32 - prefixLength)) & 0xffffffff;
    return InternetAddress.fromRawAddress(Uint8List.fromList([
      (mask >> 24) & 255,
      (mask >> 16) & 255,
      (mask >> 8) & 255,
      mask & 255,
    ]));
  }
}

class DiscoverySubnetPlanner {
  const DiscoverySubnetPlanner._();

  static List<DiscoverySubnetTarget> fromNativeDetails(
    Map<String, dynamic> details, {
    required String expectedInterfaceName,
    required Iterable<String> interfaceAddresses,
  }) {
    if (details['available'] != true ||
        details['name'] != expectedInterfaceName ||
        details['isUp'] == false ||
        details['isLoopback'] == true) {
      return const [];
    }

    final allowed = interfaceAddresses.toSet();
    final rawAddresses = details['addresses'];
    if (rawAddresses is! List) return const [];

    final targets = <DiscoverySubnetTarget>[];
    final seen = <String>{};
    for (final raw in rawAddresses) {
      if (raw is! Map) continue;
      final addressText = raw['address'];
      final prefixValue = raw['prefixLength'];
      if (addressText is! String || prefixValue is! num) continue;
      final prefix = prefixValue.toInt();
      if (prefix < 1 || prefix > 30 || prefixValue != prefix) continue;
      if (!allowed.contains(addressText)) continue;

      final address = InternetAddress.tryParse(addressText);
      if (address == null ||
          address.type != InternetAddressType.IPv4 ||
          address.isLoopback ||
          address.isMulticast ||
          address.address == '0.0.0.0' ||
          address.address == '255.255.255.255') {
        continue;
      }

      final mask = (0xffffffff << (32 - prefix)) & 0xffffffff;
      final bytes = address.rawAddress;
      final addressValue = (bytes[0] << 24) |
          (bytes[1] << 16) | (bytes[2] << 8) | bytes[3];
      final network = addressValue & mask;
      final broadcast = network | (~mask & 0xffffffff);
      if (addressValue <= network || addressValue >= broadcast) continue;

      final key = '$expectedInterfaceName|${address.address}/$prefix';
      if (!seen.add(key)) continue;
      targets.add(DiscoverySubnetTarget(
        interfaceName: expectedInterfaceName,
        localAddress: address,
        prefixLength: prefix,
      ));
    }
    return targets;
  }
}
