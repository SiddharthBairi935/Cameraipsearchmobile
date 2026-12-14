import 'package:flutter_test/flutter_test.dart';
import 'package:camera_ip_search_mobile/services/ip_assignment_preflight.dart';
import 'package:camera_ip_search_mobile/services/ip_assignment_planner.dart';

void main() {
  test('blocks occupied addresses and missing or unknown probe backends', () async {
    const preflight = IpAssignmentPreflight();
    const plan = [
      IpAssignmentTarget(deviceId: 'cam-a', currentAddress: '192.168.1.10', proposedAddress: '192.168.1.20'),
      IpAssignmentTarget(deviceId: 'cam-b', currentAddress: '192.168.1.11', proposedAddress: '192.168.1.21'),
    ];
    final result = await preflight.evaluate(plan: plan, inventoryAddresses: {'192.168.1.20'});
    expect(result[0].state, IpAssignmentPreflightState.addressConflict);
    expect(result[1].state, IpAssignmentPreflightState.probeUnavailable);
    final unknown = await preflight.evaluate(
      plan: plan,
      probe: (_) async => const IpAddressProbeResult(IpAddressProbeState.unknown, 'No platform ARP backend.'),
    );
    expect(unknown.every((r) => r.state == IpAssignmentPreflightState.probeUnavailable), isTrue);
  });

  test('only explicit clear result makes a target ready', () async {
    final result = await const IpAssignmentPreflight().evaluate(
      plan: const [IpAssignmentTarget(deviceId: 'cam-a', currentAddress: '', proposedAddress: '192.168.1.20')],
      probe: (_) async => const IpAddressProbeResult(IpAddressProbeState.clear, 'DAD reported zero responses.'),
    );
    expect(result.single.state, IpAssignmentPreflightState.ready);
  });

  test('rejects non-canonical and reserved proposed addresses', () async {
    for (final address in [
      '192.168.001.20',
      '169.254.1.20',
      '224.0.0.10',
      '127.0.0.1',
    ]) {
      var probeCalled = false;
      final result = await const IpAssignmentPreflight().evaluate(
        plan: [
          IpAssignmentTarget(
            deviceId: 'cam-a',
            currentAddress: '',
            proposedAddress: address,
          ),
        ],
        probe: (_) async {
          probeCalled = true;
          return const IpAddressProbeResult(IpAddressProbeState.clear, 'clear');
        },
      );
      expect(result.single.state, IpAssignmentPreflightState.invalidPlan);
      expect(probeCalled, isFalse);
    }
  });

  test('fails closed when reserved inventory contains an ambiguous IPv4 string', () async {
    final result = await const IpAssignmentPreflight().evaluate(
      plan: const [
        IpAssignmentTarget(
          deviceId: 'cam-a',
          currentAddress: '',
          proposedAddress: '192.168.1.20',
        ),
      ],
      inventoryAddresses: {'192.168.001.020'},
      probe: (_) async => const IpAddressProbeResult(
        IpAddressProbeState.clear,
        'clear',
      ),
    );
    expect(result.single.state, IpAssignmentPreflightState.invalidPlan);
  });

  test('a throwing native conflict probe fails closed', () async {
    final result = await const IpAssignmentPreflight().evaluate(
      plan: const [IpAssignmentTarget(deviceId: 'cam-a', currentAddress: '', proposedAddress: '192.168.1.20')],
      probe: (_) async => throw StateError('platform channel unavailable'),
    );
    expect(result.single.state, IpAssignmentPreflightState.probeUnavailable);
    expect(result.single.message, contains('Assignment is blocked'));
  });
}
