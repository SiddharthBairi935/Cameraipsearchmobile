import 'ip_assignment_planner.dart';

enum IpAddressProbeState { clear, conflict, unknown }
enum IpAssignmentPreflightState { ready, addressConflict, probeUnavailable, invalidPlan }

class IpAddressProbeResult {
  const IpAddressProbeResult(this.state, this.evidence);
  final IpAddressProbeState state;
  final String evidence;
}

class IpAssignmentPreflightResult {
  const IpAssignmentPreflightResult({
    required this.target,
    required this.state,
    required this.message,
  });
  final IpAssignmentTarget target;
  final IpAssignmentPreflightState state;
  final String message;
}

typedef IpAddressProbe = Future<IpAddressProbeResult> Function(String address);

class IpAssignmentPreflight {
  const IpAssignmentPreflight();

  Future<List<IpAssignmentPreflightResult>> evaluate({
    required List<IpAssignmentTarget> plan,
    Set<String> inventoryAddresses = const {},
    Set<String> localReservedAddresses = const {},
    IpAddressProbe? probe,
  }) async {
    final occupied = <String>{};
    var reservedAddressesValid = true;
    for (final value in {...inventoryAddresses, ...localReservedAddresses}) {
      final normalized = value.trim();
      if (normalized.isEmpty) continue;
      if (!_canonicalIpv4(normalized)) {
        reservedAddressesValid = false;
      } else {
        occupied.add(normalized);
      }
    }
    final ids = <String>{};
    final addresses = <String>{};
    var structurallyValid = plan.isNotEmpty && reservedAddressesValid;
    for (final target in plan) {
      if (target.deviceId.trim().isEmpty || !ids.add(target.deviceId.trim()) ||
          !_validIpv4(target.proposedAddress) || !addresses.add(target.proposedAddress.trim())) {
        structurallyValid = false;
      }
    }
    final results = <IpAssignmentPreflightResult>[];
    for (final target in plan) {
      if (!structurallyValid) {
        results.add(IpAssignmentPreflightResult(target: target, state: IpAssignmentPreflightState.invalidPlan,
          message: 'Plan contains missing/duplicate IDs, invalid IPv4 values or duplicate target addresses.'));
      } else if (occupied.contains(target.proposedAddress.trim())) {
        results.add(IpAssignmentPreflightResult(target: target, state: IpAssignmentPreflightState.addressConflict,
          message: 'Proposed address is reserved by inventory or local network configuration.'));
      } else if (probe == null) {
        results.add(IpAssignmentPreflightResult(target: target, state: IpAssignmentPreflightState.probeUnavailable,
          message: 'No validated live conflict-probe backend is available on this platform. Assignment is blocked.'));
      } else {
        try {
          final result = await probe(target.proposedAddress);
          switch (result.state) {
            case IpAddressProbeState.clear:
              results.add(IpAssignmentPreflightResult(
                target: target,
                state: IpAssignmentPreflightState.ready,
                message: result.evidence.isEmpty
                    ? 'No conflict detected by the configured probe.'
                    : result.evidence,
              ));
            case IpAddressProbeState.conflict:
              results.add(IpAssignmentPreflightResult(
                target: target,
                state: IpAssignmentPreflightState.addressConflict,
                message: result.evidence.isEmpty
                    ? 'A live probe detected an address conflict.'
                    : result.evidence,
              ));
            case IpAddressProbeState.unknown:
              results.add(IpAssignmentPreflightResult(
                target: target,
                state: IpAssignmentPreflightState.probeUnavailable,
                message: result.evidence.isEmpty
                    ? 'Address availability could not be verified.'
                    : result.evidence,
              ));
          }
        } catch (error) {
          // A platform-channel failure, permission error or timed-out native
          // probe is not evidence that the address is free. Fail closed.
          results.add(IpAssignmentPreflightResult(
            target: target,
            state: IpAssignmentPreflightState.probeUnavailable,
            message: 'Address availability could not be verified because the platform probe failed. Assignment is blocked.',
          ));
        }
      }
    }
    return List.unmodifiable(results);
  }

  bool _canonicalIpv4(String value) {
    final parts = value.trim().split('.');
    if (parts.length != 4) return false;
    return parts.every((part) {
      final number = int.tryParse(part);
      return number != null && number >= 0 && number <= 255 &&
          part == number.toString();
    });
  }

  bool _validIpv4(String value) {
    if (!_canonicalIpv4(value)) return false;
    final parts = value.trim().split('.').map(int.parse).toList();
    final first = parts[0];
    final second = parts[1];
    return first != 0 && first != 127 && first < 224 &&
        !(first == 169 && second == 254);
  }
}
