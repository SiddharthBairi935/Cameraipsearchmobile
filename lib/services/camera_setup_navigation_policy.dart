class CameraSetupNavigationPolicy {
  const CameraSetupNavigationPolicy._();

  static bool allows(Uri candidate, Uri selectedCamera) {
    final scheme = candidate.scheme.toLowerCase();
    return candidate.isAbsolute &&
        (scheme == 'http' || scheme == 'https') &&
        candidate.userInfo.isEmpty &&
        candidate.host.isNotEmpty &&
        candidate.host.toLowerCase() == selectedCamera.host.toLowerCase();
  }
}
