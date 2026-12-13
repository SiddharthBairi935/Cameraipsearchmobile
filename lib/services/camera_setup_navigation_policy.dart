class CameraSetupNavigationPolicy {
  const CameraSetupNavigationPolicy._();
  static bool allows(Uri candidate, Uri selectedCamera, {bool allowHttpFallback = false}) {
    final scheme = candidate.scheme.toLowerCase();
    final selectedScheme = selectedCamera.scheme.toLowerCase();
    final isWeb = scheme == 'http' || scheme == 'https';
    final isSameHost = candidate.host.isNotEmpty &&
        candidate.host.toLowerCase() == selectedCamera.host.toLowerCase();
    final isSecureDowngrade = selectedScheme == 'https' && scheme == 'http';
    return candidate.isAbsolute && isWeb && candidate.userInfo.isEmpty &&
        isSameHost && (!isSecureDowngrade || allowHttpFallback);
  }
}
