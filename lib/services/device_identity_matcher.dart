import '../models/camera_device.dart';

class DeviceIdentityMatcher {
  const DeviceIdentityMatcher._();

  static String _normalizeMac(String value) {
    final normalized = value.replaceAll(RegExp(r'[^0-9A-Fa-f]'), '').toUpperCase();
    return RegExp(r'^[0-9A-F]{12}

  static bool _knownManufacturer(String value) {
    final normalized = value.trim().toLowerCase();
    return normalized.isNotEmpty &&
        normalized != 'n/a' &&
        !normalized.contains('unknown') &&
        !normalized.contains('unverified');
  }

  static bool hasStrongIdentity(CameraDevice device) {
    return _normalizeMac(device.macAddress).isNotEmpty ||
        (device.serialNumber.trim().isNotEmpty &&
            _knownManufacturer(device.manufacturer));
  }

  static bool matches(CameraDevice expected, CameraDevice observed) {
    final expectedMac = _normalizeMac(expected.macAddress);
    final observedMac = _normalizeMac(observed.macAddress);
    if (expectedMac.isNotEmpty &&
        observedMac.isNotEmpty &&
        expectedMac != observedMac) {
      return false;
    }
    if (expectedMac.isNotEmpty && expectedMac == observedMac) return true;

    final expectedEndpoint = expected.onvifEndpoint.trim();
    final observedEndpoint = observed.onvifEndpoint.trim();
    if (expectedEndpoint.isNotEmpty &&
        observedEndpoint.isNotEmpty &&
        expectedEndpoint.toLowerCase() == observedEndpoint.toLowerCase()) {
      return true;
    }

    final expectedSerial = expected.serialNumber.trim();
    final observedSerial = observed.serialNumber.trim();
    final expectedManufacturer = expected.manufacturer.trim().toLowerCase();
    final observedManufacturer = observed.manufacturer.trim().toLowerCase();
    return expectedSerial.isNotEmpty &&
        observedSerial.toLowerCase() == expectedSerial.toLowerCase() &&
        _knownManufacturer(expectedManufacturer) &&
        _knownManufacturer(observedManufacturer) &&
        observedManufacturer == expectedManufacturer;
  }
}
).hasMatch(normalized) ? normalized : '';
  }

  static bool _knownManufacturer(String value) {
    final normalized = value.trim().toLowerCase();
    return normalized.isNotEmpty &&
        normalized != 'n/a' &&
        !normalized.contains('unknown') &&
        !normalized.contains('unverified');
  }

  static bool hasStrongIdentity(CameraDevice device) {
    return _normalizeMac(device.macAddress).isNotEmpty ||
        device.onvifEndpoint.trim().isNotEmpty ||
        (device.serialNumber.trim().isNotEmpty &&
            _knownManufacturer(device.manufacturer));
  }

  static bool matches(CameraDevice expected, CameraDevice observed) {
    final expectedMac = _normalizeMac(expected.macAddress);
    final observedMac = _normalizeMac(observed.macAddress);
    if (expectedMac.isNotEmpty &&
        observedMac.isNotEmpty &&
        expectedMac != observedMac) {
      return false;
    }
    if (expectedMac.isNotEmpty && expectedMac == observedMac) return true;

    final expectedEndpoint = expected.onvifEndpoint.trim();
    final observedEndpoint = observed.onvifEndpoint.trim();
    if (expectedEndpoint.isNotEmpty &&
        observedEndpoint.isNotEmpty &&
        expectedEndpoint.toLowerCase() == observedEndpoint.toLowerCase()) {
      return true;
    }

    final expectedSerial = expected.serialNumber.trim();
    final observedSerial = observed.serialNumber.trim();
    final expectedManufacturer = expected.manufacturer.trim().toLowerCase();
    final observedManufacturer = observed.manufacturer.trim().toLowerCase();
    return expectedSerial.isNotEmpty &&
        observedSerial.toLowerCase() == expectedSerial.toLowerCase() &&
        _knownManufacturer(expectedManufacturer) &&
        observedManufacturer == expectedManufacturer;
  }
}
