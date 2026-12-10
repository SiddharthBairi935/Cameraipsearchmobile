enum ReachabilityVisualState {
  reachable,
  notReachable,
  permissionRequired,
  unknown,
}

class ReachabilityPresentation {
  static ReachabilityVisualState state(String status) {
    final value = status.trim().toLowerCase();
    if (value == 'reachable') return ReachabilityVisualState.reachable;
    if (value == 'no response' || value == 'unreachable' || value == 'not reachable') {
      return ReachabilityVisualState.notReachable;
    }
    if (value.contains('permission')) return ReachabilityVisualState.permissionRequired;
    return ReachabilityVisualState.unknown;
  }

  static bool isNotReachable(String status) =>
      state(status) == ReachabilityVisualState.notReachable;

  static String label(String status) =>
      isNotReachable(status) ? 'Not reachable' : status;

  static const List<String> troubleshootingSteps = [
    'Confirm camera power and PoE, then check Ethernet link/activity lights.',
    'Select the network interface connected to the camera.',
    'Verify the camera IP and that the phone or computer is on a compatible subnet.',
    'Check duplicate IP addresses and router, VLAN or firewall isolation.',
    'If the camera uses a factory static IP, consult its model manual before changing adapter settings.',
  ];

  static const String diagnosticCaveat =
      'No tested TCP service responded. A firewall or disabled service can cause this result; it does not prove the camera is powered off.';
}
