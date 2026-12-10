import 'package:flutter_test/flutter_test.dart';
import 'package:camera_ip_search_mobile/models/camera_device.dart';
import 'package:camera_ip_search_mobile/services/initialization_engine.dart';

class _FakeAdapter implements CameraInitializationAdapter {
  _FakeAdapter(this.id, this.priority);
  @override
  final String id;
  @override
  final int priority;
  @override
  bool canHandle(CameraDevice device) => true;

  @override
  Future<ActivationProbeResult> probeActivation(CameraDevice device) async =>
      const ActivationProbeResult(
        status: ActivationProbeStatus.unsupported,
        authoritative: false,
        evidence: 'Fake adapter has no activation probe.',
      );

  @override
  Future<InitializationExecutionResult> initialize(
    CameraDevice device,
    InitializationCredentials credentials,
  ) async =>
      const InitializationExecutionResult(
        status: InitializationStatus.unsupported,
        verified: false,
        evidence: 'Fake adapter does not implement activation.',
      );

  @override
  Future<InitializationExecutionResult> configureNetwork(
    CameraDevice device,
    NetworkInitializationRequest request,
  ) async =>
      const InitializationExecutionResult(
        status: InitializationStatus.unsupported,
        verified: false,
        evidence: 'Fake adapter does not implement network configuration.',
      );

  @override
  Future<InitializationReport> assess(CameraDevice device) async =>
      InitializationReport(
        status: InitializationStatus.partiallySupported,
        device: device,
        vendor: 'Test',
        adapterId: id,
        verifiedReadOperations: const [],
        availableOperations: const [],
        limitations: const [],
        stableIdentityAvailable: false,
        activationVerified: false,
        activationProbeStatus: ActivationProbeStatus.unsupported,
      );
}

void main() {
  const device = CameraDevice(id: '192.0.2.5', ipAddress: '192.0.2.5');

  test('registry selects the unique highest-priority adapter', () {
    final registry = InitializationAdapterRegistry([
      _FakeAdapter('generic', 10),
      _FakeAdapter('vendor', 20),
    ]);
    expect(registry.select(device)?.id, 'vendor');
  });

  test('registry rejects an ambiguous highest-priority match', () {
    final registry = InitializationAdapterRegistry([
      _FakeAdapter('vendor-a', 20),
      _FakeAdapter('vendor-b', 20),
      _FakeAdapter('generic', 10),
    ]);
    expect(registry.select(device), isNull);
  });

  test('unknown device remains unsupported and is not marked initialized', () async {
    final engine = InitializationEngine(InitializationAdapterRegistry([]));
    final report = await engine.assess(device);
    expect(report.status, InitializationStatus.unsupported);
    expect(report.vendor, 'Unknown');
    expect(report.activationVerified, isFalse);
    expect(report.activationProbeStatus, ActivationProbeStatus.unknown);
    expect(report.limitations, isNotEmpty);
  });
}
