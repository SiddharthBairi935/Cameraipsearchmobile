import 'package:flutter_test/flutter_test.dart';
import 'package:camera_ip_search_mobile/models/camera_device.dart';
import 'package:camera_ip_search_mobile/services/device_filter.dart';

void main() {
  group('Live device filters', () {
    final now = DateTime.utc(2026, 12, 12, 12);

    test('fresh ONVIF observations are online without a separate TCP check', () {
      final device = CameraDevice(
        id: '192.0.2.10',
        ipAddress: '192.0.2.10',
        lastSeen: now.subtract(const Duration(seconds: 4)),
        discoverySources: const ['ONVIF WS-Discovery'],
      );
      expect(isDeviceOnline(device, now: now), isTrue);
    });

    test('fresh subnet candidates with an open port are online', () {
      final device = CameraDevice(
        id: '192.0.2.11',
        ipAddress: '192.0.2.11',
        isCandidate: true,
        openPorts: const [554],
        lastSeen: now.subtract(const Duration(seconds: 3)),
      );
      expect(isDeviceOnline(device, now: now), isTrue);
    });

    test('stale observations are not online', () {
      final device = CameraDevice(
        id: '192.0.2.12',
        ipAddress: '192.0.2.12',
        lastSeen: now.subtract(const Duration(seconds: 25)),
        discoverySources: const ['ONVIF WS-Discovery'],
      );
      expect(isDeviceOnline(device, now: now), isFalse);
    });

    test('manual unverified entries are not marked online without a response', () {
      final device = CameraDevice(
        id: '192.0.2.14',
        ipAddress: '192.0.2.14',
        isCandidate: true,
        lastSeen: now.subtract(const Duration(seconds: 2)),
        discoverySources: const ['Manual'],
      );
      expect(isDeviceOnline(device, now: now), isFalse);
    });

    test('Oxita UDP devices remain in the Oxita filter even if vendor text is missing', () {
      final device = CameraDevice(
        id: '192.0.2.13',
        ipAddress: '192.0.2.13',
        manufacturer: 'Unknown',
        discoverySources: const ['Project UDP 9988'],
      );
      expect(isOxitaDevice(device), isTrue);
    });
  });
}
