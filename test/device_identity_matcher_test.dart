import 'package:flutter_test/flutter_test.dart';
import 'package:camera_ip_search_mobile/models/camera_device.dart';
import 'package:camera_ip_search_mobile/services/device_identity_matcher.dart';

void main() {
  group('DeviceIdentityMatcher', () {
    test('matches normalized MAC addresses', () {
      const expected = CameraDevice(id: 'a', ipAddress: '192.168.1.10', macAddress: '00:11:22:33:44:55');
      const observed = CameraDevice(id: 'b', ipAddress: '192.168.1.99', macAddress: '0011.2233.4455');
      expect(DeviceIdentityMatcher.matches(expected, observed), isTrue);
    });

    test('rejects conflicting MAC even when serials match', () {
      const expected = CameraDevice(
        id: 'a', ipAddress: '192.168.1.10',
        macAddress: '00:11:22:33:44:55', serialNumber: 'SERIAL-1', manufacturer: 'Acme',
      );
      const observed = CameraDevice(
        id: 'b', ipAddress: '192.168.1.99',
        macAddress: '00:11:22:33:44:66', serialNumber: 'SERIAL-1', manufacturer: 'Acme',
      );
      expect(DeviceIdentityMatcher.matches(expected, observed), isFalse);
    });

    test('uses ONVIF endpoint for rediscovery but not sensitive-write identity', () {
      const expected = CameraDevice(id: 'a', ipAddress: '192.168.1.10', onvifEndpoint: 'urn:uuid:camera-1');
      const observed = CameraDevice(id: 'b', ipAddress: '192.168.1.99', onvifEndpoint: 'urn:uuid:camera-1');
      expect(DeviceIdentityMatcher.matches(expected, observed), isTrue);
      expect(DeviceIdentityMatcher.hasStrongIdentity(expected), isFalse);
    });

    test('rejects malformed MAC values as strong identity', () {
      const malformed = CameraDevice(id: 'x', ipAddress: '192.168.1.10', macAddress: 'UNKNOWN');
      expect(DeviceIdentityMatcher.hasStrongIdentity(malformed), isFalse);
    });

    test('requires serial number and known manufacturer together', () {
      const expected = CameraDevice(id: 'a', ipAddress: '192.168.1.10', serialNumber: 'SERIAL-1', manufacturer: 'Acme');
      const observed = CameraDevice(id: 'b', ipAddress: '192.168.1.99', serialNumber: 'SERIAL-1', manufacturer: 'ACME');
      expect(DeviceIdentityMatcher.matches(expected, observed), isTrue);
      expect(DeviceIdentityMatcher.hasStrongIdentity(expected), isTrue);

      const unknown = CameraDevice(id: 'c', ipAddress: '192.168.1.10', serialNumber: 'SERIAL-1');
      expect(DeviceIdentityMatcher.hasStrongIdentity(unknown), isFalse);
    });

    test('does not treat hardware ID alone as unique identity', () {
      const device = CameraDevice(id: 'a', ipAddress: '192.168.1.10', hardwareId: 'MODEL-HW-REV-A');
      expect(DeviceIdentityMatcher.hasStrongIdentity(device), isFalse);
    });
  });
}
