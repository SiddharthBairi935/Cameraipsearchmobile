import 'dart:io';
enum RecoveryPlanState { invalidInput, alreadyOnCameraSubnet, readyForManualChange, noSafeHostAddress }
class HostNetworkSnapshot { const HostNetworkSnapshot({required this.address,required this.prefixLength,this.gateway='',this.configurationMode='unknown'}); final String address; final int prefixLength; final String gateway; final String configurationMode; }
class SafeSubnetRecoveryPlan {
 const SafeSubnetRecoveryPlan({required this.state,required this.cameraAddress,required this.cameraPrefixLength,required this.originalHost,required this.diagnostic,this.temporaryHostAddress='',this.temporaryHostPrefixLength=-1,this.manualSteps=const [],this.restorationSteps=const []});
 final RecoveryPlanState state; final String cameraAddress; final int cameraPrefixLength; final HostNetworkSnapshot originalHost; final String temporaryHostAddress; final int temporaryHostPrefixLength; final String diagnostic; final List<String> manualSteps; final List<String> restorationSteps;
 bool get changesHostNetwork => false;
}
class SafeSubnetRecovery {
 const SafeSubnetRecovery._();
 static SafeSubnetRecoveryPlan buildPlan({required String cameraAddress,required int cameraPrefixLength,required HostNetworkSnapshot originalHost,Set<String> reservedAddresses=const {}}) {
  final camera=_ipv4(cameraAddress), host=_ipv4(originalHost.address);
  if(camera==null||host==null||cameraPrefixLength<1||cameraPrefixLength>30||originalHost.prefixLength<1||originalHost.prefixLength>30) return _result(RecoveryPlanState.invalidInput,cameraAddress,cameraPrefixLength,originalHost,'Provide valid IPv4 camera and current-host addresses with prefixes from /1 through /30. No network settings were changed.');
  final mask=(0xffffffff<<(32-cameraPrefixLength))&0xffffffff, network=camera&mask, broadcast=network|(~mask&0xffffffff);
  if(camera==network||camera==broadcast) return _result(RecoveryPlanState.invalidInput,cameraAddress,cameraPrefixLength,originalHost,'Camera address is the network or broadcast address for the supplied prefix.');
  if((host&mask)==network) return _result(RecoveryPlanState.alreadyOnCameraSubnet,cameraAddress,cameraPrefixLength,originalHost,'The host is already configured in the camera subnet. Try discovery before changing settings.');
  final reserved=<int>{camera,host};
  for(final value in reservedAddresses){final parsed=_ipv4(value);if(parsed==null)return _result(RecoveryPlanState.invalidInput,cameraAddress,cameraPrefixLength,originalHost,'Reserved-address input contains an invalid IPv4 address.');reserved.add(parsed);}
  var candidate=network+1;final last=broadcast-1;var examined=0;
  while(candidate<=last&&examined<4096&&reserved.contains(candidate)){candidate++;examined++;}
  if(candidate>last||examined>=4096)return _result(RecoveryPlanState.noSafeHostAddress,cameraAddress,cameraPrefixLength,originalHost,'No unreserved temporary host address was found in the bounded candidate range. Do not guess.');
  final temporary=_formatIpv4(candidate);
  return SafeSubnetRecoveryPlan(state:RecoveryPlanState.readyForManualChange,cameraAddress:cameraAddress.trim(),cameraPrefixLength:cameraPrefixLength,originalHost:originalHost,temporaryHostAddress:temporary,temporaryHostPrefixLength:cameraPrefixLength,diagnostic:'Dry-run only. Confirm the camera subnet and candidate address are unused before making any manual host-network change.',manualSteps:[
   'Record the current host address, prefix, gateway and DHCP/static mode.',
   'Disconnect other networks if routing could send camera traffic through the wrong adapter.',
   'Manually set only the selected adapter to $temporary/$cameraPrefixLength; do not configure gateway or DNS unless required.',
   'Connect to the camera network, rediscover and verify MAC/serial identity before any write.',
   'Never assign the camera address to the host; this is a temporary host address only.',
  ],restorationSteps:[
   'Restore the exact original host configuration recorded above.',
   if(originalHost.configurationMode.toLowerCase()=='dhcp') 'Re-enable DHCP and renew the lease.'\n   else if(originalHost.configurationMode.toLowerCase()=='static') 'Restore the recorded static address, prefix, gateway and DNS.'\n   else 'Original configuration mode is unknown. Restore DHCP or static mode exactly as recorded in OS settings; do not assume static.',
   'Verify the original gateway, routes and connectivity before closing recovery.',
  ]);
 }
 static SafeSubnetRecoveryPlan _result(RecoveryPlanState s,String camera,int prefix,HostNetworkSnapshot host,String diagnostic)=>SafeSubnetRecoveryPlan(state:s,cameraAddress:camera.trim(),cameraPrefixLength:prefix,originalHost:host,diagnostic:diagnostic);
 static int? _ipv4(String value){final a=InternetAddress.tryParse(value.trim());if(a==null||a.type!=InternetAddressType.IPv4)return null;final b=a.rawAddress;return(b[0]<<24)|(b[1]<<16)|(b[2]<<8)|b[3];}
 static String _formatIpv4(int v)=>[(v>>24)&255,(v>>16)&255,(v>>8)&255,v&255].join('.');
}
