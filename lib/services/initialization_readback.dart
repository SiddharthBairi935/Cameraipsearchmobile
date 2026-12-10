import '../models/camera_device.dart';

/// Compares pre-setup observations with fresh ONVIF values after rediscovery.
/// Unknown pre-setup fields are not treated as mismatches.
class InitializationReadback {
  const InitializationReadback({
    required this.hasComparableFields,
    required this.changedFields,
    required this.currentValues,
  });

  final bool hasComparableFields;
  final List<String> changedFields;
  final Map<String, String> currentValues;

  String get summary {
    if (!hasComparableFields) {
      return 'Fresh identity was rediscovered, but the pre-setup camera network configuration was not known. '
          'Current read-back: ${_formatValues(currentValues)}';
    }
    if (changedFields.isEmpty) {
      return 'Fresh ONVIF read-back matches the known pre-setup network fields. '
          'Current values: ${_formatValues(currentValues)}';
    }
    return 'Fresh ONVIF read-back detected changed fields: ${changedFields.join(', ')}. '
        'Current values: ${_formatValues(currentValues)}';
  }

  static InitializationReadback compare(CameraDevice before, CameraDevice after) {
    final values = <String, String>{
      'IP address': after.ipv4Address.isEmpty ? after.ipAddress : after.ipv4Address,
      'Subnet mask': after.ipv4SubnetMask,
      'Gateway': after.ipv4Gateway,
      'DNS': after.ipv4DnsServer,
      'DHCP': after.ipv4ConfigurationKnown
          ? (after.ipv4DhcpEnabled ? 'Enabled' : 'Disabled')
          : 'Unknown',
    };
    final changed = <String>[];
    var comparable = false;

    void compareField(String label, String oldValue, String newValue) {
      if (oldValue.trim().isEmpty || newValue.trim().isEmpty) return;
      comparable = true;
      if (oldValue.trim() != newValue.trim()) changed.add(label);
    }

    compareField('IP address', before.ipv4Address.isEmpty ? before.ipAddress : before.ipv4Address,
        after.ipv4Address.isEmpty ? after.ipAddress : after.ipv4Address);
    if (before.ipv4ConfigurationKnown && after.ipv4ConfigurationKnown) {
      compareField('Subnet mask', before.ipv4SubnetMask, after.ipv4SubnetMask);
      compareField('Gateway', before.ipv4Gateway, after.ipv4Gateway);
      compareField('DNS', before.ipv4DnsServer, after.ipv4DnsServer);
      comparable = true;
      if (before.ipv4DhcpEnabled != after.ipv4DhcpEnabled) changed.add('DHCP');
    }
    return InitializationReadback(
      hasComparableFields: comparable,
      changedFields: List.unmodifiable(changed),
      currentValues: Map.unmodifiable(values),
    );
  }

  static String _formatValues(Map<String, String> values) => values.entries
      .map((entry) => '${entry.key}: ${entry.value.isEmpty ? 'Not reported' : entry.value}')
      .join(' · ');
}
