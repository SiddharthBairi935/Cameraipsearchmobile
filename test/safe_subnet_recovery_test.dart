import 'package:flutter_test/flutter_test.dart';
import 'package:camera_ip_search_mobile/services/safe_subnet_recovery.dart';
void main(){group('SafeSubnetRecovery',(){
 const host=HostNetworkSnapshot(address:'192.168.1.20',prefixLength:24,gateway:'192.168.1.1',configurationMode:'dhcp');
 test('plans temporary host address without changing host',(){final p=SafeSubnetRecovery.buildPlan(cameraAddress:'10.0.0.50',cameraPrefixLength:24,originalHost:host);expect(p.state,RecoveryPlanState.readyForManualChange);expect(p.temporaryHostAddress,'10.0.0.1');expect(p.changesHostNetwork,isFalse);expect(p.manualSteps,isNotEmpty);expect(p.restorationSteps,isNotEmpty);});
 test('skips camera and reserved addresses',(){final p=SafeSubnetRecovery.buildPlan(cameraAddress:'10.0.0.1',cameraPrefixLength:24,originalHost:host,reservedAddresses:{'10.0.0.2'});expect(p.temporaryHostAddress,'10.0.0.3');});
 test('detects already matching subnet',(){final p=SafeSubnetRecovery.buildPlan(cameraAddress:'10.0.0.50',cameraPrefixLength:24,originalHost:const HostNetworkSnapshot(address:'10.0.0.20',prefixLength:24));expect(p.state,RecoveryPlanState.alreadyOnCameraSubnet);});
 test('rejects invalid and network addresses',(){expect(SafeSubnetRecovery.buildPlan(cameraAddress:'10.0.0.0',cameraPrefixLength:24,originalHost:host).state,RecoveryPlanState.invalidInput);expect(SafeSubnetRecovery.buildPlan(cameraAddress:'bad',cameraPrefixLength:24,originalHost:host).state,RecoveryPlanState.invalidInput);});
 test('unknown host mode does not assume static restoration',(){final p=SafeSubnetRecovery.buildPlan(cameraAddress:'10.0.0.50',cameraPrefixLength:24,originalHost:const HostNetworkSnapshot(address:'192.168.1.20',prefixLength:24,configurationMode:'unknown'));expect(p.restorationSteps.join(' '),contains('mode is unknown'));});
 test('rejects invalid reserved addresses',(){expect(SafeSubnetRecovery.buildPlan(cameraAddress:'10.0.0.50',cameraPrefixLength:24,originalHost:host,reservedAddresses:{'bad'}).state,RecoveryPlanState.invalidInput);});
});}
