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

    test('rejects a known serial conflict even when manufacturer is unknown', () {
      const expected = CameraDevice(
        id: 'a',
        ipAddress: '192.168.1.10',
        macAddress: '00:11:22:33:44:55',
        serialNumber: 'SERIAL-A',
        manufacturer: 'Unknown',
      );
      const observed = CameraDevice(
        id: 'b',
        ipAddress: '192.168.1.10',
        macAddress: '00:11:22:33:44:55',
        serialNumber: 'SERIAL-B',
        manufacturer: 'Unknown',
      );
      expect(DeviceIdentityMatcher.matchesStrongIdentity(expected, observed), isFalse);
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

    test('rejects arbitrary text wrapped around a valid-looking MAC', () {
      for (final value in [
        'garbage-00:11:22:33:44:55',
        '00:11:22:33:44:55-extra',
        '00/11/22/33/44/55',
        '00:11:22:33:44',
      ]) {
        expect(DeviceIdentityMatcher.normalizeMac(value), isEmpty);
      }
      expect(
        DeviceIdentityMatcher.normalizeMac('0011.2233.4455'),
        '001122334455',
      );
      expect(
        DeviceIdentityMatcher.normalizeMac('00-11-22-33-44-55'),
        '001122334455',
      );
    });

    test('rejects zero, broadcast and multicast MAC addresses', () {
      for (final mac in [
        '00:00:00:00:00:00',
        'FF:FF:FF:FF:FF:FF',
        '01:00:5E:00:00:01',
      ]) {
        final device = CameraDevice(
          id: 'invalid',
          ipAddress: '192.168.1.10',
          macAddress: mac,
        );
        expect(DeviceIdentityMatcher.hasStrongIdentity(device), isFalse);
      }
    });

    test('accepts locally administered unicast MAC addresses', () {
      const device = CameraDevice(
        id: 'local',
        ipAddress: '192.168.1.10',
        macAddress: '02:11:22:33:44:55',
      );
      expect(DeviceIdentityMatcher.hasStrongIdentity(device), isTrue);
    });

    test('requires serial number and known manufacturer together', () {
      const expected = CameraDevice(id: 'a', ipAddress: '192.168.1.10', serialNumber: 'SERIAL-1', manufacturer: 'Acme');
      const observed = CameraDevice(id: 'b', ipAddress: '192.168.1.99', serialNumber: 'SERIAL-1', manufacturer: 'ACME');
      expect(DeviceIdentityMatcher.matches(expected, observed), isTrue);
      expect(DeviceIdentityMatcher.hasStrongIdentity(expected), isTrue);

      const unknown = CameraDevice(id: 'c', ipAddress: '192.168.1.10', serialNumber: 'SERIAL-1');
      expect(DeviceIdentityMatcher.hasStrongIdentity(unknown), isFalse);
    });

    test('requires a known serial value as well as a known manufacturer', () {
      const placeholder = CameraDevice(
        id: 'x',
        ipAddress: '192.168.1.10',
        serialNumber: 'UNKNOWN',
        manufacturer: 'Acme',
      );
      expect(DeviceIdentityMatcher.hasStrongSerialIdentity(placeholder), isFalse);
    });

    test('does not treat placeholder serial numbers as stable identity', () {
      const placeholder = CameraDevice(
        id: 'x',
        ipAddress: '192.168.1.10',
        serialNumber: 'UNKNOWN',
        manufacturer: 'Acme',
      );
      expect(DeviceIdentityMatcher.hasStrongIdentity(placeholder), isFalse);
    });

    test('does not treat hardware ID alone as unique identity', () {
      const device = CameraDevice(id: 'a', ipAddress: '192.168.1.10', hardwareId: 'MODEL-HW-REV-A');
      expect(DeviceIdentityMatcher.hasStrongIdentity(device), isFalse);
    });

    test('does not accept an endpoint match when a known MAC is missing', () {
      const expected = CameraDevice(id: 'a', ipAddress: '192.0.2.10', macAddress: '00:11:22:33:44:55', onvifEndpoint: 'urn:uuid:camera-1');
      const observed = CameraDevice(id: 'b', ipAddress: '192.0.2.99', onvifEndpoint: 'urn:uuid:camera-1');
      expect(DeviceIdentityMatcher.matches(expected, observed), isTrue);
      expect(DeviceIdentityMatcher.matchesStrongIdentity(expected, observed), isFalse);
    });

    test('strong identity requires the same MAC or serial/vendor pair', () {
      const expected = CameraDevice(id: 'a', ipAddress: '192.0.2.10', serialNumber: 'SERIAL-1', manufacturer: 'Acme');
      const same = CameraDevice(id: 'b', ipAddress: '192.0.2.99', serialNumber: 'serial-1', manufacturer: 'ACME');
      const different = CameraDevice(id: 'c', ipAddress: '192.0.2.99', serialNumber: 'SERIAL-2', manufacturer: 'Acme');
      expect(DeviceIdentityMatcher.matchesStrongIdentity(expected, same), isTrue);
      expect(DeviceIdentityMatcher.matchesStrongIdentity(expected, different), isFalse);
    });

    test('checks every stable identifier available on the selected camera', () {
      const expected = CameraDevice(id: 'a', ipAddress: '192.0.2.10', macAddress: '00:11:22:33:44:55', serialNumber: 'SERIAL-1', manufacturer: 'Acme');
      const same = CameraDevice(id: 'b', ipAddress: '192.0.2.99', macAddress: '0011.2233.4455', serialNumber: 'SERIAL-1', manufacturer: 'ACME');
      const wrongSerial = CameraDevice(id: 'c', ipAddress: '192.0.2.99', macAddress: '0011.2233.4455', serialNumber: 'SERIAL-2', manufacturer: 'ACME');
      expect(DeviceIdentityMatcher.matchesStrongIdentity(expected, same), isTrue);
      expect(DeviceIdentityMatcher.matchesStrongIdentity(expected, wrongSerial), isFalse);
      expect(DeviceIdentityMatcher.matches(expected, wrongSerial), isFalse);
    });
  });
}
