import 'dart:io';

typedef CameraWebHttpProbe = Future<int?> Function(Uri uri);

class CameraWebEndpoint {
  const CameraWebEndpoint({required this.uri, required this.statusCode});

  final Uri uri;
  final int statusCode;
}

/// Finds a real HTTP(S) service on a discovered camera.
///
/// This deliberately uses the platform TLS trust store and never accepts
/// invalid certificates. Redirect responses are rejected because the mobile
/// app hands the page to the system browser, whose navigation cannot be
/// constrained to the selected camera host.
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

    final probes = await Future.wait(urls.map((uri) async {
      final status = await _probe(uri);
      // Do not hand a redirect to the system browser: it could navigate to a
      // different host outside the app's same-camera navigation boundary.
      return status == null || status < 200 || status >= 600 ||
              (status >= 300 && status < 400)
          ? null
          : CameraWebEndpoint(uri: uri, statusCode: status);
    }));

    // Prefer a validated HTTPS endpoint. A response status (including 401,
    // 403 or 404) proves an HTTP server answered; it does not prove activation.
    for (final endpoint in probes) {
      if (endpoint != null) return endpoint;
    }
    return null;
  }

  static Future<int?> _probeHttp(Uri uri) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(milliseconds: 1400)
      ..idleTimeout = const Duration(seconds: 1);
    try {
      Future<int?> send(String method) async {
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
        return response.statusCode;
      }

      var status = await send('HEAD');
      if (status == HttpStatus.methodNotAllowed ||
          status == HttpStatus.notImplemented) {
        status = await send('GET');
      }
      return status;
    } catch (_) {
      // Includes connection failures and untrusted/invalid TLS certificates.
      // The app must not weaken TLS validation to make a camera page load.
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
