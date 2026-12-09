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
/// invalid certificates. Redirects are not followed, so a camera cannot send
/// the probe to another host or network.
class CameraWebEndpointDetector {
  CameraWebEndpointDetector({CameraWebHttpProbe? probe})
      : _probe = probe ?? _probeHttp;

  final CameraWebHttpProbe _probe;

  static const List<int> _commonPorts = [
    443, 8443, 80, 8080, 8000, 8899, 8888, 81, 82,
  ];

  Future<CameraWebEndpoint?> detect({
    required String host,
    Iterable<int> observedPorts = const [],
  }) async {
    final address = InternetAddress.tryParse(host.trim());
    if (address == null ||
        address.type != InternetAddressType.IPv4 ||
        address.isLoopback ||
        address.isMulticast ||
        address.isAnyLocal ||
        address.address == '255.255.255.255') {
      return null;
    }

    final observed = observedPorts.toSet();
    final ports = <int>{
      ...observed.where((port) => port >= 1 && port <= 65535),
      ..._commonPorts,
    }.toList()
      ..sort((a, b) {
        final aSecure = a == 443 || a == 8443;
        final bSecure = b == 443 || b == 8443;
        if (aSecure != bSecure) return aSecure ? -1 : 1;
        final aObserved = observed.contains(a);
        final bObserved = observed.contains(b);
        if (aObserved != bObserved) return aObserved ? -1 : 1;
        return _commonPorts.indexOf(a).compareTo(_commonPorts.indexOf(b));
      });

    final probes = await Future.wait(ports.map((port) async {
      final secure = port == 443 || port == 8443;
      final uri = Uri(
        scheme: secure ? 'https' : 'http',
        host: address.address,
        port: port == (secure ? 443 : 80) ? null : port,
      );
      final status = await _probe(uri);
      return status == null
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
