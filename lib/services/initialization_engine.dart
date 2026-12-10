import '../models/camera_device.dart';
import 'device_identity_matcher.dart';
import 'onvif_device_service.dart';

enum InitializationStatus {
  unsupported,
  partiallySupported,
  readyForConfiguration,
  initialized,
  failed,
}

enum ActivationProbeStatus {
  unknown,
  alreadyInitialized,
  activationRequired,
  authenticationRequired,
  unsupported,
  failed,
}

class InitializationCredentials {
  const InitializationCredentials({required this.username, required this.password});
  final String username;
  final String password;
}

class ActivationProbeResult {
  const ActivationProbeResult({
    required this.status,
    required this.authoritative,
    required this.evidence,
  });
  final ActivationProbeStatus status;
  final bool authoritative;
  final String evidence;
}

class NetworkInitializationRequest {
  const NetworkInitializationRequest({
    required this.useDhcp,
    this.address = '',
    this.subnetMask = '',
    this.gateway = '',
    this.configureDns = false,
    this.dnsFromDhcp = true,
    this.dnsServers = const [],
  });
  final bool useDhcp;
  final String address;
  final String subnetMask;
  final String gateway;
  final bool configureDns;
  final bool dnsFromDhcp;
  final List<String> dnsServers;
}

class InitializationExecutionResult {
  const InitializationExecutionResult({
    required this.status,
    required this.verified,
    required this.evidence,
    this.device,
  });
  final InitializationStatus status;
  final bool verified;
  final String evidence;
  final CameraDevice? device;
}

class InitializationReport {
  const InitializationReport({
    required this.status,
    required this.device,
    required this.vendor,
    required this.adapterId,
    required this.verifiedReadOperations,
    required this.availableOperations,
    required this.limitations,
    required this.stableIdentityAvailable,
    required this.activationVerified,
    required this.activationProbeStatus,
    this.diagnostic = '',
  });

  final InitializationStatus status;
  final CameraDevice device;
  final String vendor;
  final String adapterId;
  final List<String> verifiedReadOperations;
  final List<String> availableOperations;
  final List<String> limitations;
  final bool stableIdentityAvailable;
  final bool activationVerified;
  final ActivationProbeStatus activationProbeStatus;
  final String diagnostic;

  bool get canConfigureNetwork =>
      stableIdentityAvailable && availableOperations.contains('Configure network');
}

abstract interface class CameraInitializationAdapter {
  String get id;
  int get priority;
  bool canHandle(CameraDevice device);
  Future<ActivationProbeResult> probeActivation(CameraDevice device);
  Future<InitializationExecutionResult> initialize(
    CameraDevice device,
    InitializationCredentials credentials,
  );
  Future<InitializationExecutionResult> configureNetwork(
    CameraDevice device,
    NetworkInitializationRequest request,
  );
  Future<InitializationReport> assess(CameraDevice device);
}

/// Selects exactly one highest-priority adapter. Ties are rejected instead of
/// silently depending on registration order.
class InitializationAdapterRegistry {
  InitializationAdapterRegistry(Iterable<CameraInitializationAdapter> adapters)
      : _adapters = List.unmodifiable(adapters);

  final List<CameraInitializationAdapter> _adapters;

  CameraInitializationAdapter? select(CameraDevice device) {
    final matches = _adapters.where((adapter) => adapter.canHandle(device)).toList();
    if (matches.isEmpty) return null;
    matches.sort((a, b) => b.priority.compareTo(a.priority));
    if (matches.length > 1 && matches[0].priority == matches[1].priority) {
      return null;
    }
    return matches.first;
  }

  List<String> get adapterIds => List.unmodifiable(_adapters.map((a) => a.id));
}

class OnvifInitializationAdapter implements CameraInitializationAdapter {
  OnvifInitializationAdapter(this._service);

  final OnvifDeviceService _service;

  @override
  String get id => 'onvif';

  @override
  int get priority => 10;

  @override
  bool canHandle(CameraDevice device) => _service.isSafeEndpoint(device);

  @override
  Future<ActivationProbeResult> probeActivation(CameraDevice device) async =>
      const ActivationProbeResult(
        status: ActivationProbeStatus.unsupported,
        authoritative: false,
        evidence: 'ONVIF does not define universal first-time activation.',
      );

  @override
  Future<InitializationExecutionResult> initialize(
    CameraDevice device,
    InitializationCredentials credentials,
  ) async =>
      const InitializationExecutionResult(
        status: InitializationStatus.unsupported,
        verified: false,
        evidence: 'Generic ONVIF cannot universally create initial credentials or activate cameras.',
      );

  @override
  Future<InitializationExecutionResult> configureNetwork(
    CameraDevice device,
    NetworkInitializationRequest request,
  ) async {
    if (!DeviceIdentityMatcher.hasStrongIdentity(device)) {
      throw const OnvifException(
        'Network configuration is blocked until a stable MAC address or serial-number/manufacturer identity is available.',
      );
    }

    var current = device;
    var dnsVerified = !request.configureDns;
    final network = request.useDhcp
        ? await _service.setDhcp(current, enabled: true)
        : await _service.applyStaticIpv4(
            current,
            address: request.address,
            subnetMask: request.subnetMask,
            gateway: request.gateway,
          );
    if (!network.verified) {
      return InitializationExecutionResult(
        status: InitializationStatus.partiallySupported,
        verified: false,
        evidence: network.message,
        device: network.device,
      );
    }
    current = network.device;

    if (request.configureDns) {
      final dns = await _service.setDns(
        current,
        fromDhcp: request.dnsFromDhcp,
        servers: request.dnsFromDhcp ? const [] : request.dnsServers,
      );
      if (!dns.verified) {
        return InitializationExecutionResult(
          status: InitializationStatus.partiallySupported,
          verified: false,
          evidence: 'Network address configuration was verified, but DNS was not: ${dns.message}',
          device: dns.device,
        );
      }
      current = dns.device;
      dnsVerified = dns.verified;
    }

    final refreshed = await _service.refresh(current);
    final addressVerified = request.useDhcp
        ? refreshed.ipv4ConfigurationKnown && refreshed.ipv4DhcpEnabled
        : refreshed.ipv4ConfigurationKnown &&
            refreshed.ipv4Address == request.address.trim() &&
            refreshed.ipv4SubnetMask == request.subnetMask.trim() &&
            refreshed.ipv4DhcpEnabled == false &&
            (request.gateway.trim().isEmpty ||
                refreshed.ipv4Gateway == request.gateway.trim());
    final verified = addressVerified && dnsVerified;
    return InitializationExecutionResult(
      status: InitializationStatus.partiallySupported,
      verified: verified,
      evidence: verified
          ? 'Requested network configuration was independently read back. Camera activation remains a separate, unverified step.'
          : 'The camera responded, but the final network read-back did not prove every requested field. Activation remains unverified.',
      device: refreshed,
    );
  }

  @override
  Future<InitializationReport> assess(CameraDevice device) async {
    final refreshed = await _service.refresh(device);
    final reads = <String>[
      if (refreshed.discoverySources.contains('ONVIF GetDeviceInformation'))
        'GetDeviceInformation',
      if (refreshed.discoverySources.contains('ONVIF GetCapabilities'))
        'GetCapabilities',
      if (refreshed.discoverySources.contains('ONVIF GetServices'))
        'GetServices',
      if (refreshed.discoverySources.contains('ONVIF GetNetworkInterfaces'))
        'GetNetworkInterfaces',
      if (refreshed.discoverySources.contains('ONVIF GetDNS')) 'GetDNS',
    ];
    final vendor = _vendorName(refreshed.manufacturer, refreshed.model);
    final stableIdentity = DeviceIdentityMatcher.hasStrongIdentity(refreshed);
    final activationProbe = await probeActivation(refreshed);

    return InitializationReport(
      status: InitializationStatus.partiallySupported,
      device: refreshed,
      vendor: vendor,
      adapterId: id,
      verifiedReadOperations: List.unmodifiable(reads),
      availableOperations: List.unmodifiable([
        if (refreshed.ipv4ConfigurationKnown) 'Configure network',
      ]),
      limitations: const [
        'Generic ONVIF does not define universal first-time activation.',
        'Initial password creation requires an authorized vendor workflow.',
        'A successful request is not proof of a verified configuration change.',
      ],
      stableIdentityAvailable: stableIdentity,
      activationVerified: activationProbe.authoritative &&
          activationProbe.status == ActivationProbeStatus.alreadyInitialized,
      activationProbeStatus: activationProbe.status,
      diagnostic: reads.isEmpty
          ? 'The endpoint was reachable, but no ONVIF read operation was confirmed.'
          : 'ONVIF device information was refreshed. Activation remains unverified.',
    );
  }

  static String _vendorName(String manufacturer, String model) {
    final value = '$manufacturer $model'.toLowerCase();
    if (value.contains('cp plus') || value.contains('cp-plus')) return 'CP PLUS';
    if (value.contains('prama')) return 'Prama';
    if (value.contains('hikvision')) return 'Hikvision';
    if (value.contains('dahua')) return 'Dahua';
    final normalized = manufacturer.trim();
    return normalized.isEmpty || normalized.toLowerCase() == 'unknown'
        ? 'Unknown'
        : normalized;
  }
}

class InitializationEngine {
  InitializationEngine(this._registry);
  final InitializationAdapterRegistry _registry;

  Future<InitializationExecutionResult> initialize(
    CameraDevice device,
    InitializationCredentials credentials,
  ) async {
    if (!DeviceIdentityMatcher.hasStrongIdentity(device)) {
      return const InitializationExecutionResult(
        status: InitializationStatus.unsupported,
        verified: false,
        evidence: 'Activation is blocked until a stable MAC address or serial-number/manufacturer identity is available.',
      );
    }
    final adapter = _registry.select(device);
    if (adapter == null) {
      return const InitializationExecutionResult(
        status: InitializationStatus.unsupported,
        verified: false,
        evidence: 'No unambiguous activation adapter is available for this device.',
      );
    }
    try {
      final probe = await adapter.probeActivation(device);
      if (!probe.authoritative) {
        return InitializationExecutionResult(
          status: InitializationStatus.unsupported,
          verified: false,
          evidence: 'Activation probe was not authoritative; no activation write was attempted. ${probe.evidence}',
          device: device,
        );
      }
      if (probe.status == ActivationProbeStatus.alreadyInitialized) {
        return InitializationExecutionResult(
          status: InitializationStatus.partiallySupported,
          verified: true,
          evidence: 'The adapter authoritatively confirmed activation. Other initialization steps still require verification. ${probe.evidence}',
          device: device,
        );
      }
      if (probe.status != ActivationProbeStatus.activationRequired &&
          probe.status != ActivationProbeStatus.authenticationRequired) {
        return InitializationExecutionResult(
          status: InitializationStatus.unsupported,
          verified: false,
          evidence: 'The activation probe did not authorize an activation attempt. ${probe.evidence}',
          device: device,
        );
      }
      return await adapter.initialize(device, credentials);
    } on OnvifException catch (error) {
      return InitializationExecutionResult(
        status: InitializationStatus.failed,
        verified: false,
        evidence: error.message,
        device: device,
      );
    }
  }

  Future<InitializationExecutionResult> configureNetwork(
    CameraDevice device,
    NetworkInitializationRequest request,
  ) async {
    if (!DeviceIdentityMatcher.hasStrongIdentity(device)) {
      return const InitializationExecutionResult(
        status: InitializationStatus.unsupported,
        verified: false,
        evidence: 'Network configuration is blocked until a stable device identity is available.',
      );
    }
    final adapter = _registry.select(device);
    if (adapter == null) {
      return const InitializationExecutionResult(
        status: InitializationStatus.unsupported,
        verified: false,
        evidence: 'No unambiguous protocol adapter supports network configuration.',
      );
    }
    try {
      return await adapter.configureNetwork(device, request);
    } on OnvifException catch (error) {
      return InitializationExecutionResult(
        status: InitializationStatus.failed,
        verified: false,
        evidence: error.message,
        device: device,
      );
    }
  }

  Future<InitializationReport> assess(CameraDevice device) async {
    final adapter = _registry.select(device);
    if (adapter == null) {
      return InitializationReport(
        status: InitializationStatus.unsupported,
        device: device,
        vendor: OnvifInitializationAdapter._vendorName(
          device.manufacturer, device.model),
        adapterId: '',
        verifiedReadOperations: const [],
        availableOperations: const [],
        limitations: const [
          'No unambiguous protocol adapter is available for this device.',
          'Unknown devices remain visible; IP address and open ports do not prove vendor support.',
        ],
        stableIdentityAvailable: DeviceIdentityMatcher.hasStrongIdentity(device),
        activationVerified: false,
        activationProbeStatus: ActivationProbeStatus.unknown,
        diagnostic: 'No compatible adapter matched the discovered device.',
      );
    }
    try {
      return await adapter.assess(device);
    } on OnvifException catch (error) {
      return InitializationReport(
        status: InitializationStatus.failed,
        device: device,
        vendor: device.manufacturer,
        adapterId: adapter.id,
        verifiedReadOperations: const [],
        availableOperations: const [],
        limitations: const ['Readiness assessment did not complete. No device settings were changed.'],
        stableIdentityAvailable: DeviceIdentityMatcher.hasStrongIdentity(device),
        activationVerified: false,
        activationProbeStatus: ActivationProbeStatus.failed,
        diagnostic: error.message,
      );
    }
  }
}
