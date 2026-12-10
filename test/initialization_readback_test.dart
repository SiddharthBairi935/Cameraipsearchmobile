import 'package:flutter_test/flutter_test.dart';
import 'package:camera_ip_search_mobile/models/camera_device.dart';
import 'package:camera_ip_search_mobile/services/initialization_readback.dart';

void main() {
  CameraDevice camera({
    String ip = '192.168.1.20',
    String mask = '255.255.255.0',
    String gateway = '192.168.1.1',
    String dns = '192.168.1.1',
    bool dhcp = false,
    bool known = true,
  }) => CameraDevice(
    id: 'camera-1',
    ipAddress: ip,
    ipv4Address: ip,
    ipv4SubnetMask: mask,
    ipv4Gateway: gateway,
    ipv4DnsServer: dns,
    ipv4DhcpEnabled: dhcp,
    ipv4ConfigurationKnown: known,
  );

  test('reports matching known network read-back', () {
    final result = InitializationReadback.compare(camera(), camera());
    expect(result.hasComparableFields, isTrue);
    expect(result.changedFields, isEmpty);
    expect(result.summary, contains('matches'));
  });

  test('reports changed address, gateway and DHCP mode', () {
    final result = InitializationReadback.compare(
      camera(),
      camera(ip: '192.168.10.20', gateway: '192.168.10.1', dhcp: true),
    );
    expect(result.changedFields, containsAll(['IP address', 'Gateway', 'DHCP']));
    expect(result.summary, contains('192.168.10.20'));
  });

  test('does not treat unknown baseline configuration as a mismatch', () {
    final result = InitializationReadback.compare(
      camera(known: false),
      camera(ip: '192.168.10.20', known: true),
    );
    expect(result.changedFields, ['IP address']);
    expect(result.summary, contains('IP address'));
  });

  test('reports incomplete data when no comparable fields exist', () {
    final result = InitializationReadback.compare(
      camera(ip: '', known: false),
      camera(ip: '', known: false),
    );
    expect(result.hasComparableFields, isFalse);
    expect(result.summary, contains('not known'));
  });
}
