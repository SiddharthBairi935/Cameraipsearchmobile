import 'package:flutter_test/flutter_test.dart';
import 'package:camera_ip_search_mobile/services/camera_web_endpoint_detector.dart';

void main() {
  group('CameraWebEndpointDetector', () {
    test('prefers HTTPS when both web services respond', () async {
      final detector = CameraWebEndpointDetector(
        probe: (uri) async => 200,
      );

      final endpoint = await detector.detect(
        host: '192.168.1.20',
        observedPorts: const [80, 443],
      );

      expect(endpoint, isNotNull);
      expect(endpoint!.uri.scheme, 'https');
      expect(endpoint.uri.port, 443);
      expect(endpoint.statusCode, 200);
    });

    test('probes observed non-standard HTTP ports', () async {
      final detector = CameraWebEndpointDetector(
        probe: (uri) async =>
            uri.scheme == 'http' && uri.port == 12345 ? 401 : null,
      );

      final endpoint = await detector.detect(
        host: '192.168.1.20',
        observedPorts: const [12345],
      );

      expect(endpoint, isNotNull);
      expect(endpoint!.uri.port, 12345);
      expect(endpoint.statusCode, 401);
    });

    test('detects HTTPS on an observed non-standard port', () async {
      final detector = CameraWebEndpointDetector(
        probe: (uri) async =>
            uri.scheme == 'https' && uri.port == 9443 ? 200 : null,
      );

      final endpoint = await detector.detect(
        host: '192.168.1.20',
        observedPorts: const [9443],
      );

      expect(endpoint, isNotNull);
      expect(endpoint!.uri.scheme, 'https');
      expect(endpoint.uri.port, 9443);
    });

    test('rejects non-IPv4, loopback and multicast targets', () async {
      final detector = CameraWebEndpointDetector(probe: (uri) async => 200);
      expect(await detector.detect(host: 'localhost'), isNull);
      expect(await detector.detect(host: '127.0.0.1'), isNull);
      expect(await detector.detect(host: '224.0.0.1'), isNull);
      expect(await detector.detect(host: '2001:db8::1'), isNull);
    });

    test('rejects redirect responses before opening the system browser', () async {
      final detector = CameraWebEndpointDetector(probe: (uri) async => 302);
      expect(await detector.detect(
        host: '192.168.1.20',
        observedPorts: const [80],
      ), isNull);
    });

    test('returns null when no HTTP service responds', () async {
      final detector = CameraWebEndpointDetector(probe: (uri) async => null);
      expect(await detector.detect(host: '192.168.1.20'), isNull);
    });
  });
}
