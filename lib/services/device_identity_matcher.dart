import '../models/camera_device.dart';

class DeviceIdentityMatcher {
  const DeviceIdentityMatcher._();

  static String normalizeMac(String value) {
    final normalized = value.replaceAll(RegExp(r'[^0-9A-Fa-f]'), '').toUpperCase();
    if (!RegExp(r'^[0-9A-F]{12}$').hasMatch(normalized) ||
        normalized == '000000000000' ||
        normalized == 'FFFFFFFFFFFF') {
      return '';
    }
    final firstOctet = int.parse(normalized.substring(0, 2), radix: 16);
    // Ethernet interface identities must be individual unicast addresses.
    // Locally administered unicast MACs remain valid.
    if ((firstOctet & 0x01) != 0) return '';
    return normalized;
  }

  static String formatMac(String value) {
    final normalized = normalizeMac(value);
    if (normalized.isEmpty) return '';
    return RegExp(r'.{2}')
        .allMatches(normalized)
        .map((match) => match.group(0)!)
        .join(':');
  }
  static bool _knownManufacturer(String value) {
    final normalized = value.trim().toLowerCase();
    return normalized.isNotEmpty &&
        normalized != 'n/a' &&
        !normalized.contains('unknown') &&
        !normalized.contains('unverified');
  }

  /// Strong identity is required before a sensitive network write.
  /// An ONVIF endpoint remains useful for rediscovery, but is not unique
  /// enough by itself to authorize a write.
  static bool hasStrongIdentity(CameraDevice device) {
    return normalizeMac(device.macAddress).isNotEmpty ||
        (device.serialNumber.trim().isNotEmpty &&
            _knownManufacturer(device.manufacturer));
  }


  /// Compares only stable physical identity. Endpoint UUIDs may help find a
  /// candidate for refresh, but cannot replace a known MAC or serial/vendor pair.
  static bool matchesStrongIdentity(CameraDevice expected, CameraDevice observed) {
    final expectedMac = normalizeMac(expected.macAddress);
    if (expectedMac.isNotEmpty) {
      final observedMac = normalizeMac(observed.macAddress);
      if (observedMac.isEmpty || expectedMac != observedMac) return false;
    }

    final expectedSerial = expected.serialNumber.trim();
    final observedSerial = observed.serialNumber.trim();
    final expectedManufacturer = expected.manufacturer.trim().toLowerCase();
    final observedManufacturer = observed.manufacturer.trim().toLowerCase();
    final hasSerialIdentity = expectedSerial.isNotEmpty &&
        _knownManufacturer(expectedManufacturer);
    if (hasSerialIdentity) {
      if (observedSerial.toLowerCase() != expectedSerial.toLowerCase() ||
          !_knownManufacturer(observedManufacturer) ||
          observedManufacturer != expectedManufacturer) {
        return false;
      }
    }
    return expectedMac.isNotEmpty || hasSerialIdentity;
  }

  /// Looser candidate correlation for rediscovery/refresh only. Never use this
  /// method to authorize a sensitive write or claim a strong identity match.
  static bool matches(CameraDevice expected, CameraDevice observed) {
    final expectedMac = normalizeMac(expected.macAddress);
    final observedMac = normalizeMac(observed.macAddress);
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
).hasMatch(normalized) ||
        normalized == '000000000000' ||
        normalized == 'FFFFFFFFFFFF') {
      return '';
    }
    final firstOctet = int.parse(normalized.substring(0, 2), radix: 16);
    // Ethernet interface identities must be individual unicast addresses.
    // Locally administered unicast MACs remain valid.
    if ((firstOctet & 0x01) != 0) return '';
    return normalized;
  }

  static String formatMac(String value) {
    final normalized = normalizeMac(value);
    if (normalized.isEmpty) return '';
    return RegExp(r'.{2}')
        .allMatches(normalized)
        .map((match) => match.group(0)!)
        .join(':');
  }

  static bool _knownManufacturer(String value) {
    final normalized = value.trim().toLowerCase();
    return normalized.isNotEmpty &&
        normalized != 'n/a' &&
        !normalized.contains('unknown') &&
        !normalized.contains('unverified');
  }

  /// Strong identity is required before a sensitive network write.
  /// An ONVIF endpoint remains useful for rediscovery, but is not unique
  /// enough by itself to authorize a write.
  static bool hasStrongIdentity(CameraDevice device) {
    return normalizeMac(device.macAddress).isNotEmpty ||
        (device.serialNumber.trim().isNotEmpty &&
            _knownManufacturer(device.manufacturer));
  }


  /// Compares only stable physical identity. Endpoint UUIDs may help find a
  /// candidate for refresh, but cannot replace a known MAC or serial/vendor pair.
  static bool matchesStrongIdentity(CameraDevice expected, CameraDevice observed) {
    final expectedMac = normalizeMac(expected.macAddress);
    if (expectedMac.isNotEmpty) {
      final observedMac = normalizeMac(observed.macAddress);
      if (observedMac.isEmpty || expectedMac != observedMac) return false;
    }

    final expectedSerial = expected.serialNumber.trim();
    final observedSerial = observed.serialNumber.trim();
    final expectedManufacturer = expected.manufacturer.trim().toLowerCase();
    final observedManufacturer = observed.manufacturer.trim().toLowerCase();
    final hasSerialIdentity = expectedSerial.isNotEmpty &&
        _knownManufacturer(expectedManufacturer);
    if (hasSerialIdentity) {
      if (observedSerial.toLowerCase() != expectedSerial.toLowerCase() ||
          !_knownManufacturer(observedManufacturer) ||
          observedManufacturer != expectedManufacturer) {
        return false;
      }
    }
    return expectedMac.isNotEmpty || hasSerialIdentity;
  }

  /// Looser candidate correlation for rediscovery/refresh only. Never use this
  /// method to authorize a sensitive write or claim a strong identity match.
  static bool matches(CameraDevice expected, CameraDevice observed) {
    final expectedMac = normalizeMac(expected.macAddress);
    final observedMac = normalizeMac(observed.macAddress);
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
