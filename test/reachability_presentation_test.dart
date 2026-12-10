import 'package:flutter_test/flutter_test.dart';
import 'package:camera_ip_search_mobile/services/reachability_presentation.dart';

void main() {
  group('Reachability presentation', () {
    test('uses a distinct green semantic state for reachable', () {
      expect(ReachabilityPresentation.state('Reachable'), ReachabilityVisualState.reachable);
      expect(ReachabilityPresentation.label('Reachable'), 'Reachable');
    });

    test('normalizes failed TCP probes to Not reachable', () {
      for (final status in ['No response', 'Unreachable', 'Not reachable']) {
        expect(ReachabilityPresentation.state(status), ReachabilityVisualState.notReachable);
        expect(ReachabilityPresentation.label(status), 'Not reachable');
      }
    });

    test('keeps unknown and permission states distinct', () {
      expect(ReachabilityPresentation.state('Not checked'), ReachabilityVisualState.unknown);
      expect(ReachabilityPresentation.state('Permission required'), ReachabilityVisualState.permissionRequired);
      expect(ReachabilityPresentation.label('Not checked'), 'Not checked');
    });

    test('provides actionable network recovery guidance', () {
      expect(ReachabilityPresentation.troubleshootingSteps, hasLength(5));
      expect(ReachabilityPresentation.troubleshootingSteps.join(' '), contains('subnet'));
      expect(ReachabilityPresentation.diagnosticCaveat, contains('firewall'));
    });
  });
}
