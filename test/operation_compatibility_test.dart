import 'package:flutter_test/flutter_test.dart';
import 'package:camera_ip_search_mobile/services/operation_compatibility.dart';

void main() {
  group('OperationCompatibility stream evidence', () {
    test('reports ONVIF stream URI discovery as implemented', () {
      final entries = OperationCompatibility.evaluate(
        discoverySources: const [],
        capabilities: const ['Service: Media'],
      );
      final stream = entries.singleWhere(
        (entry) => entry.operation == 'Discover ONVIF stream URI',
      );
      expect(stream.status, OperationEvidenceStatus.authenticationNotVerified);
    });

    test('records a successful ONVIF stream URI response', () {
      final entries = OperationCompatibility.evaluate(
        discoverySources: const ['ONVIF GetStreamUri'],
        capabilities: const ['Service: Media'],
      );
      final stream = entries.singleWhere(
        (entry) => entry.operation == 'Discover ONVIF stream URI',
      );
      expect(stream.status, OperationEvidenceStatus.deviceResponded);
    });

    test('reports manual RTSP playback as implemented but device support unreported', () {
      final entries = OperationCompatibility.evaluate(
        discoverySources: const [],
        capabilities: const [],
      );
      final stream = entries.singleWhere(
        (entry) => entry.operation == 'Manual RTSP playback',
      );
      expect(stream.status, OperationEvidenceStatus.serviceNotReported);
    });
  });
}