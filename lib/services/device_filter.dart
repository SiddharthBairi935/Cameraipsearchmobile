import '../models/camera_device.dart';

/// A direct TCP reachability check is authoritative. A fresh protocol or
/// subnet observation is also online evidence for the live discovery window.
bool isDeviceOnline(CameraDevice device, {DateTime? now}) {
  if (device.reachabilityStatus == 'Reachable') return true;
  final seen = device.lastSeen;
  if (seen == null) return false;
  final age = (now ?? DateTime.now()).difference(seen);
  if (age.isNegative || age > const Duration(seconds: 20)) return false;
  if (device.isCandidate) return device.openPorts.isNotEmpty;
  return device.discoverySources.any((source) {
    final value = source.toLowerCase();
    return value.startsWith('onvif') ||
        value.startsWith('ssdp') ||
        value.contains('project udp 9988') ||
        value.contains('oxita');
  });
}

bool isOxitaDevice(CameraDevice device) =>
    device.manufacturer.trim().toLowerCase() == 'oxita' ||
    device.discoverySources.any((source) =>
        source.toLowerCase().contains('project udp 9988') ||
        source.toLowerCase().contains('oxita'));
