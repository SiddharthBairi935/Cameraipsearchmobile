import 'dart:io';

class CameraWebProbeResponse {
  const CameraWebProbeResponse({
    required this.uri,
    required this.statusCode,
  });

  final Uri uri;
  final int statusCode;
}

typedef CameraWebHttpProbe = Future<CameraWebProbeResponse?> Function(Uri uri);

class CameraWebEndpoint {
  const CameraWebEndpoint({required this.uri, required this.statusCode});

  final Uri uri;
  final int statusCode;
}

/// Finds a real HTTP(S) service on a discovered camera.
///
/// Probes without sending credentials. A same-camera self-signed certificate
/// may be accepted for endpoint detection only; the embedded browser still
/// requires a separate, explicit one-time user decision before proceeding.
/// Redirects are followed manually only when they remain on the selected
/// camera host; cross-host redirects are rejected before opening the browser.
class CameraWebEndpointDetector {
  CameraWebEndpointDetector({CameraWebHttpProbe? probe})
      : _probe = probe ?? _probeHttp;

  final CameraWebHttpProbe _probe;

  Future<CameraWebEndpoint?> detect({
    required String host,
    Iterable<int> observedPorts = const [],
  }) async {
    final address = InternetAddress.tryParse(host.trim());
    if (address == null ||
        address.type != InternetAddressType.IPv4 ||
        address.isLoopback ||
        address.isMulticast ||
        address.address == '0.0.0.0' ||
        address.address == '255.255.255.255') {
      return null;
    }

    final observed = observedPorts
        .where((port) => port >= 1 && port <= 65535)
        .toSet();
    final securePorts = <int>{443, 8443, ...observed};
    final plainPorts = <int>{80, 8080, 8000, 8899, 8888, 81, 82, ...observed};
    final extraSecure = securePorts
        .where((port) => port != 443 && port != 8443)
        .toList()
      ..sort();
    final extraPlain = plainPorts
        .where((port) => !const [80, 8080, 8000, 8899, 8888, 81, 82].contains(port))
        .toList()
      ..sort();
    final orderedSecure = [443, 8443, ...extraSecure];
    final orderedPlain = [80, 8080, 8000, 8899, 8888, 81, 82, ...extraPlain];
    final urls = <Uri>[
      for (final port in orderedSecure)
        Uri(scheme: 'https', host: address.address, port: port == 443 ? null : port),
      for (final port in orderedPlain)
        Uri(scheme: 'http', host: address.address, port: port == 80 ? null : port),
    ];

    final probes = await Future.wait(urls.map(_probe));
    for (var index = 0; index < probes.length; index++) {
      final response = probes[index];
      if (response == null ||
          response.statusCode < 200 ||
          response.statusCode >= 600 ||
          (response.statusCode >= 300 && response.statusCode < 400) ||
          response.uri.host.toLowerCase() != address.address.toLowerCase() ||
          (response.uri.scheme != 'http' && response.uri.scheme != 'https') ||
          response.uri.userInfo.isNotEmpty ||
          (urls[index].scheme == 'https' && response.uri.scheme != 'https')) {
        continue;
      }
      return CameraWebEndpoint(
        uri: response.uri,
        statusCode: response.statusCode,
      );
    }
    return null;
  }

  static Future<CameraWebProbeResponse?> _probeHttp(Uri initialUri) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(milliseconds: 1400)
      ..idleTimeout = const Duration(seconds: 1)
      // This client performs only unauthenticated endpoint probes. Accept a
      // certificate exception only for the exact selected camera IP so that
      // legacy self-signed camera pages can be detected. The WebView requires
      // a separate explicit one-time confirmation before loading that page.
      ..badCertificateCallback = (certificate, host, port) =>
          host.toLowerCase() == initialUri.host.toLowerCase();
    try {
      Future<_CameraHttpResponse?> send(Uri uri, String method) async {
        final request = await client.openUrl(method, uri)
            .timeout(const Duration(milliseconds: 1800));
        request.followRedirects = false;
        request.maxRedirects = 0;
        request.headers.set(HttpHeaders.acceptHeader, 'text/html,application/xhtml+xml,*/*');
        if (method == 'GET') {
          request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-0');
        }
        final response = await request.close()
            .timeout(const Duration(milliseconds: 1800));
        return _CameraHttpResponse(
          response.statusCode,
          response.headers.value(HttpHeaders.locationHeader),
        );
      }

      var current = initialUri;
      for (var redirect = 0; redirect <= 4; redirect++) {
        var response = await send(current, 'HEAD');
        if (response == null) return null;
        if (response.statusCode == HttpStatus.methodNotAllowed ||
            response.statusCode == HttpStatus.notImplemented) {
          response = await send(current, 'GET');
          if (response == null) return null;
        }

        final status = response.statusCode;
        if (status >= 300 && status < 400) {
          final location = response.location;
          if (location == null || location.trim().isEmpty || redirect == 4) {
            return null;
          }
          final next = current.resolve(location);
          if ((next.scheme != 'http' && next.scheme != 'https') ||
              next.host.toLowerCase() != initialUri.host.toLowerCase() ||
              next.userInfo.isNotEmpty ||
              next.hasFragment ||
              (current.scheme == 'https' && next.scheme != 'https')) {
            return null;
          }
          current = next;
          continue;
        }
        return CameraWebProbeResponse(uri: current, statusCode: status);
      }
      return null;
    } catch (_) {
      // Includes connection failures and untrusted/invalid TLS certificates.
      // The app must not weaken TLS validation to make a camera page load.
      return null;
    } finally {
      client.close(force: true);
    }
  }
}

class _CameraHttpResponse {
  const _CameraHttpResponse(this.statusCode, this.location);

  final int statusCode;
  final String? location;
}
