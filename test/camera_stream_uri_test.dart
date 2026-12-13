import 'package:flutter_test/flutter_test.dart';
import 'package:camera_ip_search_mobile/services/camera_stream_uri.dart';

void main() {
  group('Camera RTSP URL validation', () {
    test('accepts a stream URL on the selected camera and attaches credentials', () {
      final result = buildCameraStreamUri(
        cameraIp: '192.168.1.50',
        rawUrl: 'rtsp://192.168.1.50:554/stream1',
        username: 'operator',
        password: 'secret',
      );
      expect(result.isSuccess, isTrue);
      expect(result.uri!.scheme, 'rtsp');
      expect(result.uri!.host, '192.168.1.50');
      expect(result.uri!.path, '/stream1');
      expect(result.uri!.userInfo, 'operator:secret');
    });

    test('accepts RTSP default port when URL omits explicit port', () {
      final result = buildCameraStreamUri(
        cameraIp: '192.168.1.50',
        rawUrl: 'rtsp://192.168.1.50/stream1',
      );
      expect(result.isSuccess, isTrue);
      expect(result.uri!.path, '/stream1');
    });

    test('rejects a URL targeting a different host', () {
      final result = buildCameraStreamUri(
        cameraIp: '192.168.1.50',
        rawUrl: 'rtsp://192.168.1.99:554/stream1',
      );
      expect(result.isSuccess, isFalse);
    });

    test('rejects credentials embedded in a pasted URL', () {
      final result = buildCameraStreamUri(
        cameraIp: '192.168.1.50',
        rawUrl: 'rtsp://admin:password@192.168.1.50:554/stream1',
      );
      expect(result.isSuccess, isFalse);
    });

    test('rejects non-RTSP schemes and password without username', () {
      expect(buildCameraStreamUri(
        cameraIp: '192.168.1.50',
        rawUrl: 'http://192.168.1.50/video',
      ).isSuccess, isFalse);
      expect(buildCameraStreamUri(
        cameraIp: '192.168.1.50',
        rawUrl: 'rtsp://192.168.1.50:554/stream1',
        password: 'secret',
      ).isSuccess, isFalse);
    });

    test('redacts credentials in RTSP query strings from player errors', () {
      final safe = redactCameraStreamError(
        'Failed to open rtsp://192.168.1.50/live?user=admin&password=hidden',
      );
      expect(safe, contains('?[redacted]'));
      expect(safe, isNot(contains('hidden')));
      expect(safe, isNot(contains('admin')));
    });
  });
}
