class CameraStreamUriResult {
  const CameraStreamUriResult._(this.uri, this.error);

  const CameraStreamUriResult.success(Uri uri) : this._(uri, null);
  const CameraStreamUriResult.failure(String error) : this._(null, error);

  final Uri? uri;
  final String? error;

  bool get isSuccess => uri != null;
}

/// Validates that an RTSP URL points to the selected camera before playback.
///
/// Credentials are supplied separately and are never accepted from a pasted
/// URL, preventing accidental credential leakage when sharing the URL field.
CameraStreamUriResult buildCameraStreamUri({
  required String cameraIp,
  required String rawUrl,
  String username = '',
  String password = '',
}) {
  final parsed = Uri.tryParse(rawUrl.trim());
  if (parsed == null ||
      (parsed.scheme != 'rtsp' && parsed.scheme != 'rtsps') ||
      parsed.host.isEmpty) {
    return const CameraStreamUriResult.failure(
      'Enter a valid rtsp:// or rtsps:// camera stream URL.',
    );
  }
  if (parsed.host != cameraIp ||
      parsed.userInfo.isNotEmpty ||
      parsed.fragment.isNotEmpty) {
    return const CameraStreamUriResult.failure(
      'The stream URL must use this camera IP and must not contain embedded credentials or a fragment.',
    );
  }
  if (parsed.hasPort && (parsed.port < 1 || parsed.port > 65535)) {
    return const CameraStreamUriResult.failure('The RTSP port is invalid.');
  }
  if (username.trim().isEmpty && password.isNotEmpty) {
    return const CameraStreamUriResult.failure(
      'Enter a username as well as the password, or leave both blank.',
    );
  }
  final uri = username.trim().isEmpty
      ? parsed
      : parsed.replace(userInfo: '${username.trim()}:$password');
  return CameraStreamUriResult.success(uri);
}

/// Removes URL user-info and query strings from player errors before display.
/// RTSP query parameters may contain credentials on some camera firmware.
String redactCameraStreamError(String message) => message
    .replaceAll(RegExp(r'://[^/@\s]+:[^/@\s]+@'), '://***@')
    .replaceAll(RegExp(r'\?[^\s#]+'), '?[redacted]');
