import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:camera_ip_search_mobile/models/camera_device.dart';
import 'package:camera_ip_search_mobile/services/device_discovery_service.dart';
import 'package:camera_ip_search_mobile/services/tcp_port_probe.dart';

void main() {
  group('Subnet scan progress formatting', () {
    test('candidate count is numeric for empty and populated results', () {
      expect(formatSubnetCandidateCount(<String>{}), '0');
      expect(formatSubnetCandidateCount({'192.168.1.20', '192.168.1.21'}), '2');
    });
  });

  group('Live-only discovery session', () {
    test('manual candidates are held in memory and stop clears every result', () async {
      final service = DeviceDiscoveryService();
      service.updateDevice(const CameraDevice(
        id: '192.168.1.40',
        ipAddress: '192.168.1.40',
        isCandidate: true,
        discoverySources: ['Manual'],
      ));
      expect(service.devices, hasLength(1));
      expect(service.devices.single.ipAddress, '192.168.1.40');
      await service.cancelDiscovery();
      expect(service.devices, isEmpty);
      expect(service.isLiveSession, isFalse);
      service.dispose();
    });

    test('manual candidates from a later session replace the previous session', () async {
      final service = DeviceDiscoveryService();
      service.updateDevice(const CameraDevice(
        id: '192.168.1.41',
        ipAddress: '192.168.1.41',
        discoverySources: ['Manual'],
      ));
      await service.cancelDiscovery();
      service.updateDevice(const CameraDevice(
        id: '192.168.1.42',
        ipAddress: '192.168.1.42',
        discoverySources: ['Manual'],
      ));
      expect(service.devices.map((device) => device.ipAddress), ['192.168.1.42']);
      service.dispose();
    });


    test('ignores malformed saved MAC text when correlating a confirmed camera', () {
      final service = DeviceDiscoveryService();
      const previous = CameraDevice(
        id: 'camera-old',
        ipAddress: '192.168.1.20',
        macAddress: 'bad00:11:22:33:44:55',
        onvifEndpoint: 'urn:uuid:camera-identity',
        manufacturer: 'Acme',
        serialNumber: 'SERIAL-1',
      );
      const refreshed = CameraDevice(
        id: 'camera-new',
        ipAddress: '192.168.1.30',
        macAddress: '00:11:22:33:44:55',
        onvifEndpoint: 'urn:uuid:camera-identity',
        manufacturer: 'Acme',
        serialNumber: 'SERIAL-1',
        discoverySources: ['ONVIF GetDeviceInformation'],
      );
      service.mergeObservedDeviceForTesting(previous);
      service.mergeObservedDeviceForTesting(refreshed);
      expect(service.devices, hasLength(1));
      expect(service.devices.single.ipAddress, '192.168.1.30');
      service.dispose();
    });

    test('updates reachability using the same key used by live discovery', () {
      final service = DeviceDiscoveryService();
      const device = CameraDevice(
        id: 'custom-camera-id',
        ipAddress: '192.168.1.44',
        discoverySources: ['ONVIF WS-Discovery'],
      );
      service.mergeObservedDeviceForTesting(device);
      service.updateReachability(device, 'Reachable');
      expect(service.devices.single.reachabilityStatus, 'Reachable');
      service.dispose();
    });

    test('keeps conflicting serial identities separate when MAC and IP are reused', () {
      final service = DeviceDiscoveryService();
      const first = CameraDevice(
        id: 'camera-a',
        ipAddress: '192.168.1.50',
        macAddress: '00:11:22:33:44:55',
        manufacturer: 'Acme',
        model: 'Cam X',
        serialNumber: 'SERIAL-A',
        onvifEndpoint: 'urn:uuid:camera-a',
        discoverySources: ['ONVIF GetDeviceInformation'],
      );
      const second = CameraDevice(
        id: 'camera-b',
        ipAddress: '192.168.1.50',
        macAddress: '00:11:22:33:44:55',
        manufacturer: 'Acme',
        model: 'Cam X',
        serialNumber: 'SERIAL-B',
        onvifEndpoint: 'urn:uuid:camera-b',
        discoverySources: ['ONVIF GetDeviceInformation'],
      );

      service.mergeObservedDeviceForTesting(first);
      service.mergeObservedDeviceForTesting(second);
      expect(service.devices, hasLength(2));
      expect(service.devices.map((device) => device.serialNumber).toSet(),
          {'SERIAL-A', 'SERIAL-B'});

      service.updateReachability(second, 'Reachable');
      final bySerial = {
        for (final device in service.devices) device.serialNumber: device,
      };
      expect(bySerial['SERIAL-A']!.reachabilityStatus, 'Not checked');
      expect(bySerial['SERIAL-B']!.reachabilityStatus, 'Reachable');
      service.dispose();
    });

    test('partial device updates preserve confirmed metadata', () {
      final service = DeviceDiscoveryService();
      const original = CameraDevice(
        id: 'camera-a',
        ipAddress: '192.168.1.51',
        macAddress: '00:11:22:33:44:66',
        manufacturer: 'Acme',
        model: 'Cam Y',
        serialNumber: 'SERIAL-Y',
        networkSummary: '192.168.1.51 / 255.255.255.0',
        discoverySources: ['ONVIF WS-Discovery'],
      );
      service.mergeObservedDeviceForTesting(original);
      service.updateDevice(original.copyWith(
        userLabel: 'Front gate',
        discoverySources: ['ONVIF GetStreamUri'],
      ));
      expect(service.devices, hasLength(1));
      expect(service.devices.single.userLabel, 'Front gate');
      expect(service.devices.single.manufacturer, 'Acme');
      expect(service.devices.single.model, 'Cam Y');
      expect(service.devices.single.serialNumber, 'SERIAL-Y');
      expect(service.devices.single.networkSummary,
          '192.168.1.51 / 255.255.255.0');
      expect(service.devices.single.discoverySources,
          containsAll(['ONVIF WS-Discovery', 'ONVIF GetStreamUri']));
      service.dispose();
    });

    test('does not deduplicate identical host IPs across separate interfaces', () {
      final service = DeviceDiscoveryService();
      expect(
        service.registerSubnetHostForScan(
          '192.168.1.50',
          interfaceName: 'eth0',
          sourceAddress: '192.168.1.2',
        ),
        isTrue,
      );
      expect(
        service.registerSubnetHostForScan(
          '192.168.1.50',
          interfaceName: 'wlan0',
          sourceAddress: '192.168.1.3',
        ),
        isTrue,
      );
      expect(
        service.registerSubnetHostForScan(
          '192.168.1.50',
          interfaceName: 'eth0',
          sourceAddress: '192.168.1.2',
        ),
        isFalse,
      );
      service.dispose();
    });

    test('clears stale network profile when a verified camera reappears at a new IP', () {
      final service = DeviceDiscoveryService();
      const previous = CameraDevice(
        id: '00:11:22:33:44:55',
        ipAddress: '192.168.1.20',
        macAddress: '00:11:22:33:44:55',
        deviceServiceUrl: 'http://192.168.1.20/onvif/device_service',
        networkInterfaceToken: 'if0',
        networkSummary: '192.168.1.20/24',
        ipv4ConfigurationKnown: true,
        ipv4Address: '192.168.1.20',
        ipv4SubnetMask: '255.255.255.0',
        ipv4Gateway: '192.168.1.1',
        ipv4DnsServer: '8.8.8.8',
        discoverySources: ['ONVIF GetNetworkInterfaces'],
      );
      const moved = CameraDevice(
        id: '00:11:22:33:44:55',
        ipAddress: '192.168.1.30',
        macAddress: '00:11:22:33:44:55',
        deviceServiceUrl: 'http://192.168.1.30/onvif/device_service',
        networkInterfaceToken: 'if0',
        networkSummary: '192.168.1.20/24',
        ipv4ConfigurationKnown: true,
        ipv4Address: '192.168.1.20',
        ipv4SubnetMask: '255.255.255.0',
        ipv4Gateway: '192.168.1.1',
        ipv4DnsServer: '8.8.8.8',
        discoverySources: ['ONVIF WS-Discovery'],
      );
      service.mergeObservedDeviceForTesting(previous);
      service.mergeObservedDeviceForTesting(moved);

      final current = service.devices.single;
      expect(current.ipAddress, '192.168.1.30');
      expect(current.deviceServiceUrl, moved.deviceServiceUrl);
      expect(current.networkInterfaceToken, isEmpty);
      expect(current.ipv4ConfigurationKnown, isFalse);
      expect(current.ipv4Address, isEmpty);
      expect(current.ipv4DnsServer, isEmpty);
      service.dispose();
    });

    test('keeps weak candidates with the same IP separate across interfaces', () {
      final service = DeviceDiscoveryService();
      const ethernet = CameraDevice(
        id: '192.168.1.50',
        ipAddress: '192.168.1.50',
        interfaceName: 'eth0',
        isCandidate: true,
        discoverySources: ['Local subnet TCP scan'],
      );
      const wifi = CameraDevice(
        id: '192.168.1.50',
        ipAddress: '192.168.1.50',
        interfaceName: 'wlan0',
        isCandidate: true,
        discoverySources: ['Local subnet TCP scan'],
      );

      service.mergeObservedDeviceForTesting(ethernet);
      service.mergeObservedDeviceForTesting(wifi);
      expect(service.devices, hasLength(2));
      expect(service.devices.map((device) => device.interfaceName).toSet(),
          {'eth0', 'wlan0'});

      service.updateReachability(wifi, 'Reachable');
      final byInterface = {
        for (final device in service.devices) device.interfaceName: device,
      };
      expect(byInterface['eth0']!.reachabilityStatus, 'Not checked');
      expect(byInterface['wlan0']!.reachabilityStatus, 'Reachable');
      service.dispose();
    });

    test('clears address-bound live metadata after IP change with a fresh interface profile', () {
      final service = DeviceDiscoveryService();
      const previous = CameraDevice(
        id: 'camera-a',
        ipAddress: '192.168.1.20',
        macAddress: '00:11:22:33:44:55',
        manufacturer: 'Acme',
        serialNumber: 'SERIAL-A',
        deviceServiceUrl: 'http://192.168.1.20/onvif/device_service',
        networkInterfaceToken: 'if0',
        networkSummary: 'old network profile',
        ipv4ConfigurationKnown: true,
        ipv4Address: '192.168.1.20',
        openPorts: [80, 554],
        reachabilityStatus: 'Reachable',
        reachabilityCheckedAt: '2026-12-14T07:00:00Z',
        lastSuccessfulResponseAt: '2026-12-14T07:00:00Z',
        discoverySources: ['ONVIF GetNetworkInterfaces'],
      );
      const moved = CameraDevice(
        id: 'camera-a',
        ipAddress: '192.168.1.30',
        macAddress: '00:11:22:33:44:55',
        manufacturer: 'Acme',
        serialNumber: 'SERIAL-A',
        networkInterfaceToken: 'if1',
        networkSummary: 'new network profile',
        ipv4ConfigurationKnown: true,
        ipv4Address: '192.168.1.30',
        discoverySources: [
          'ONVIF WS-Discovery',
          'ONVIF GetNetworkInterfaces',
        ],
        reachabilityStatus: 'Not checked',
      );

      service.mergeObservedDeviceForTesting(previous);
      service.mergeObservedDeviceForTesting(moved);

      final current = service.devices.single;
      expect(current.ipAddress, '192.168.1.30');
      expect(current.deviceServiceUrl, isEmpty);
      expect(current.networkSummary, 'new network profile');
      expect(current.ipv4Address, '192.168.1.30');
      expect(current.ipv4ConfigurationKnown, isTrue);
      expect(current.networkInterfaceToken, 'if1');
      expect(current.openPorts, isEmpty);
      expect(current.reachabilityStatus, 'Not checked');
      expect(current.reachabilityCheckedAt, isEmpty);
      expect(current.lastSuccessfulResponseAt, isEmpty);
      service.dispose();
    });

    test('TCP-only candidates have a longer retention window than protocol observations', () {
      final service = DeviceDiscoveryService();
      final now = DateTime.now();
      service.updateDevice(const CameraDevice(
        id: '192.168.1.60',
        ipAddress: '192.168.1.60',
        isCandidate: true,
        discoverySources: ['Local subnet TCP scan'],
      ), observedAt: now.subtract(const Duration(seconds: 90)));
      service.updateDevice(const CameraDevice(
        id: '192.168.1.61',
        ipAddress: '192.168.1.61',
        discoverySources: ['ONVIF WS-Discovery'],
      ), observedAt: now.subtract(const Duration(seconds: 25)));

      service.expireStaleDevices(now: now);

      expect(service.devices.map((device) => device.ipAddress), ['192.168.1.60']);
      service.dispose();
    });

    test('TCP-only candidates expire after the extended retention window', () {
      final service = DeviceDiscoveryService();
      final now = DateTime.now();
      service.updateDevice(const CameraDevice(
        id: '192.168.1.62',
        ipAddress: '192.168.1.62',
        isCandidate: true,
        discoverySources: ['Local subnet TCP scan'],
      ), observedAt: now.subtract(const Duration(minutes: 3)));

      service.expireStaleDevices(now: now);

      expect(service.devices, isEmpty);
      service.dispose();
    });

    test('overlapping subnet targets schedule each host only once per live session', () {
      final service = DeviceDiscoveryService();
      expect(service.registerSubnetHostForScan('192.168.10.20'), isTrue);
      expect(service.registerSubnetHostForScan('192.168.10.20'), isFalse);
      expect(service.registerSubnetHostForScan('192.168.10.21'), isTrue);
      service.dispose();
    });

    test('devices that stop responding expire after the grace window', () {
      final service = DeviceDiscoveryService();
      final now = DateTime.now();
      service.updateDevice(const CameraDevice(
        id: '192.168.1.50',
        ipAddress: '192.168.1.50',
        discoverySources: ['ONVIF WS-Discovery'],
      ), observedAt: now.subtract(const Duration(seconds: 25)));
      service.updateDevice(const CameraDevice(
        id: '192.168.1.51',
        ipAddress: '192.168.1.51',
        discoverySources: ['ONVIF WS-Discovery'],
      ), observedAt: now);

      service.expireStaleDevices(now: now);

      expect(service.devices.map((device) => device.ipAddress), ['192.168.1.51']);
      service.dispose();
    });
  });
  group('Prioritized subnet discovery phases', () {
    test('fast camera ports run before lower-priority deep service ports', () {
      const fast = DeviceDiscoveryService.fastSubnetPorts;
      const deep = DeviceDiscoveryService.deepSubnetPorts;
      expect(fast, containsAll([80, 443, 554, 8000, 8080]));
      expect(deep, containsAll([22, 23, 445, 3389, 9100]));
      expect(fast.toSet().intersection(deep.toSet()), isEmpty);
      expect(fast.toSet().length, fast.length);
      expect(deep.toSet().length, deep.length);
    });
  });

  group('Concurrent TCP port probing', () {
    test('probes service ports concurrently and returns only open ports', () async {
      final started = <int>[];
      var active = 0;
      var peak = 0;
      final open = <int>{80, 554, 8000};

      final result = await probeTcpPorts(
        address: InternetAddress('192.0.2.10'),
        sourceAddress: InternetAddress('192.0.2.2'),
        ports: [22, 80, 443, 554, 8000],
        connector: (address, port, source, timeout) async {
          started.add(port);
          active++;
          if (active > peak) peak = active;
          await Future<void>.delayed(const Duration(milliseconds: 5));
          active--;
          return open.contains(port);
        },
      );

      expect(started, [22, 80, 443, 554, 8000]);
      expect(peak, 5, reason: 'all port probes for a host should run concurrently');
      expect(result, [80, 554, 8000]);
    });

    test('treats closed and timed-out ports as negative observations', () async {
      final result = await probeTcpPorts(
        address: InternetAddress('192.0.2.10'),
        sourceAddress: InternetAddress('192.0.2.2'),
        ports: [80, 443],
        connector: (address, port, source, timeout) async {
          if (port == 80) throw const SocketException('connection refused');
          throw TimeoutException('filtered');
        },
      );
      expect(result, isEmpty);
    });
  });
}
