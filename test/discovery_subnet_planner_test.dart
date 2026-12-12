import 'package:flutter_test/flutter_test.dart';
import 'package:camera_ip_search_mobile/services/discovery_subnet_planner.dart';

void main() {
  group('DiscoverySubnetPlanner', () {
    test('uses the actual native prefix and creates the correct mask', () {
      final targets = DiscoverySubnetPlanner.fromNativeDetails(
        {
          'available': true,
          'name': 'wlan0',
          'isUp': true,
          'isLoopback': false,
          'addresses': [
            {'address': '192.168.10.25', 'prefixLength': 24},
          ],
        },
        expectedInterfaceName: 'wlan0',
        interfaceAddresses: ['192.168.10.25'],
      );

      expect(targets, hasLength(1));
      expect(targets.single.localAddress.address, '192.168.10.25');
      expect(targets.single.prefixLength, 24);
      expect(targets.single.subnetMask.address, '255.255.255.0');
    });

    test('supports non-/24 prefixes without guessing', () {
      final targets = DiscoverySubnetPlanner.fromNativeDetails(
        {
          'available': true,
          'name': 'eth0',
          'addresses': [
            {'address': '10.20.30.4', 'prefixLength': 20},
            {'address': '172.16.8.2', 'prefixLength': 30},
          ],
        },
        expectedInterfaceName: 'eth0',
        interfaceAddresses: ['10.20.30.4', '172.16.8.2'],
      );

      expect(targets, hasLength(2));
      expect(targets[0].subnetMask.address, '255.255.240.0');
      expect(targets[1].subnetMask.address, '255.255.255.252');
    });

    test('rejects details for another interface or an address not on that interface', () {
      final details = {
        'available': true,
        'name': 'wlan0',
        'addresses': [
          {'address': '192.168.1.10', 'prefixLength': 24},
        ],
      };
      expect(
        DiscoverySubnetPlanner.fromNativeDetails(
          details,
          expectedInterfaceName: 'eth0',
          interfaceAddresses: ['192.168.1.10'],
        ),
        isEmpty,
      );
      expect(
        DiscoverySubnetPlanner.fromNativeDetails(
          details,
          expectedInterfaceName: 'wlan0',
          interfaceAddresses: ['10.0.0.5'],
        ),
        isEmpty,
      );
    });

    test('rejects down, loopback, invalid-prefix and duplicate interface entries', () {
      final targets = DiscoverySubnetPlanner.fromNativeDetails(
        {
          'available': true,
          'name': 'wlan0',
          'isUp': false,
          'addresses': [
            {'address': '192.168.1.10', 'prefixLength': 24},
          ],
        },
        expectedInterfaceName: 'wlan0',
        interfaceAddresses: ['192.168.1.10'],
      );
      expect(targets, isEmpty);

      final valid = DiscoverySubnetPlanner.fromNativeDetails(
        {
          'available': true,
          'name': 'wlan0',
          'isUp': true,
          'isLoopback': false,
          'addresses': [
            {'address': '127.0.0.1', 'prefixLength': 8},
            {'address': '192.168.1.10', 'prefixLength': 31},
            {'address': '192.168.1.0', 'prefixLength': 24},
            {'address': '192.168.1.255', 'prefixLength': 24},
            {'address': '192.168.1.10', 'prefixLength': 24},
            {'address': '192.168.1.10', 'prefixLength': 24},
          ],
        },
        expectedInterfaceName: 'wlan0',
        interfaceAddresses: ['127.0.0.1', '192.168.1.0', '192.168.1.255', '192.168.1.10'],
      );
      expect(valid, hasLength(1));
      expect(valid.single.prefixLength, 24);
    });
  });
}
