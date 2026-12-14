import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:xml/xml.dart';

import '../models/camera_device.dart';
import 'device_identity_matcher.dart';
import 'onvif_device_service.dart';
import 'onvif_probe_builder.dart';
import 'ssdp_discovery_parser.dart';
import 'discovery_subnet_planner.dart';
import 'tcp_port_probe.dart';

@visibleForTesting
String formatSubnetCandidateCount(Set<String> candidates) => candidates.length.toString();

class DeviceDiscoveryService extends ChangeNotifier {
  DeviceDiscoveryService({OnvifDeviceService? onvifService, this.onOperation})
      : _onvif = onvifService ?? OnvifDeviceService();

  final void Function(String operation, String target, String outcome, String details)? onOperation;

  final OnvifDeviceService _onvif;
  bool _cancelSubnet = false;
  bool _isSubnetScanning = false;
  bool _isSubnetPlanning = false;
  String _subnetPhase = 'Idle';
  DateTime? _subnetStartedAt;
  Duration _subnetElapsed = Duration.zero;
  bool get isSubnetScanning => _isSubnetScanning || _isSubnetPlanning;
  String get subnetPhase => _subnetPhase;
  Duration get subnetElapsed => _isSubnetScanning && _subnetStartedAt != null
      ? DateTime.now().difference(_subnetStartedAt!)
      : _subnetElapsed;
  String get subnetElapsedLabel {
    final elapsed = subnetElapsed;
    final minutes = elapsed.inMinutes.toString().padLeft(2, '0');
    final seconds = (elapsed.inSeconds % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }
  bool _cancelReachability = false;
  int _discoveryGeneration = 0;
  int _liveSessionGeneration = 0;
  bool _automaticSubnetSweepStarted = false;
  String? _lastSubnetScanSummary;
  String _selectedInterfaceName = '';
  String get selectedInterfaceName => _selectedInterfaceName;
  static const projectPort = 9988;
  static const onvifPort = 3702;
  static const ssdpPort = 1900;
  static const fastSubnetPorts = [80, 443, 554, 8000, 8080, 8554, 8899, 34567, 37777, 25001];
  static const deepSubnetPorts = [22, 23, 53, 81, 135, 139, 445, 515, 631, 2869, 3389, 5000, 5001, 5357, 7547, 8001, 8081, 8443, 9000, 9100];
  static final InternetAddress ssdpGroup = InternetAddress('239.255.255.250');
  static final InternetAddress onvifGroup = InternetAddress('239.255.255.250');

  final Map<String, CameraDevice> _devices = {};
  final Set<String> _seenThisRun = {};
  // Prevent overlapping interface prefixes from scheduling the same host twice
  // during one automatic multi-interface subnet sweep.
  final Set<String> _scannedSubnetHosts = {};
  final List<RawDatagramSocket> _sockets = [];
  Timer? _timeout;
  Timer? _refreshTimer;
  Timer? _expiryTimer;
  bool _continuousSession = false;
  bool get isLiveSession => _continuousSession;
  int _sequence = DateTime.now().millisecondsSinceEpoch & 0x7fffffff;
  bool _isScanning = false;
  bool _disposed = false;
  String _status = 'Ready to discover cameras on your local network.';

  List<CameraDevice> get devices => _devices.values.toList()
    ..sort((a, b) => a.ipAddress.compareTo(b.ipAddress));
  bool get isScanning => _isScanning;
  String get status => _status;

  @visibleForTesting
  void mergeObservedDeviceForTesting(CameraDevice device) => _merge(device);

  void updateDevice(CameraDevice device, {DateTime? observedAt}) {
    if (_disposed) return;
    device = device.copyWith(lastSeen: observedAt ?? DateTime.now());
    final matched = _matchingKey(device);
    final key = _storageKeyFor(device, matchedKey: matched);
    if (key.isEmpty) return;
    final existing = _devices[matched ?? key];
    _devices.remove(matched);
    _devices[key] = existing == null
        ? device.copyWith(id: key)
        : existing.copyWith(
            id: key,
            userLabel: device.userLabel,
            discoverySources: {...existing.discoverySources, ...device.discoverySources}.toList(),
            lastSeen: observedAt ?? device.lastSeen ?? existing.lastSeen,
          );
    notifyListeners();
  }



  void updateReachability(CameraDevice device, String result) {
    if (_disposed) return;
    final key = _matchingKey(device);
    if (key == null) return;
    final existing = _devices[key];
    if (existing != null) {
      _devices[key] = existing.copyWith(reachabilityStatus: result);
      notifyListeners();
    }
  }

  void _setStatus(String value) {
    _status = value;
    if (!_disposed) notifyListeners();
  }

  Future<void> startDiscovery({String interfaceName = '', bool continuous = true, bool preserveSession = false}) async {
    if (_disposed || _isScanning) return;
    if (isSubnetScanning && !preserveSession) {
      _setStatus('A subnet scan is still stopping. Wait for it to finish before starting a new discovery session.');
      return;
    }
    if (!preserveSession) {
      await cancelDiscovery(notify: false);
      _devices.clear();
      _seenThisRun.clear();
      _automaticSubnetSweepStarted = false;
      _lastSubnetScanSummary = null;
      _scannedSubnetHosts.clear();
      _cancelSubnet = false;
      _expiryTimer?.cancel();
      _expiryTimer = Timer.periodic(
        const Duration(seconds: 5),
        (_) => expireStaleDevices(),
      );
      notifyListeners();
    }
    if (!await _ensureLocalNetworkAccess()) {
      _continuousSession = false;
      _devices.clear();
      _seenThisRun.clear();
      notifyListeners();
      if (!_disposed) _setStatus('Local network permission is required to discover cameras.');
      onOperation?.call('Discovery', interfaceName, 'Failed', 'Local network permission was not granted.');
      return;
    }
    if (_disposed) return;
    _continuousSession = continuous;
    _selectedInterfaceName = interfaceName;
    final generation = ++_discoveryGeneration;
    _isScanning = true;
    _seenThisRun.clear();
    _setStatus('Checking active IPv4 network interfaces…');

    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLinkLocal: true,
        includeLoopback: false,
      );
      if (generation != _discoveryGeneration) { return; }
      final selectedInterfaces = interfaces.where((interface) =>
          interfaceName.isEmpty || interface.name == interfaceName).toList();
      await _acquireMulticastLock();
      if (generation != _discoveryGeneration) { _closeSockets(); return; }
      for (final interface in selectedInterfaces) {
        if (generation != _discoveryGeneration) { return; }
        for (final address in interface.addresses) {
          if (generation != _discoveryGeneration) { return; }
          if (address.type != InternetAddressType.IPv4 ||
              address.isLoopback) { continue; }
          await _openInterface(interface, address, generation);
          if (generation != _discoveryGeneration) { _closeSockets(); return; }
        }
      }
      if (_sockets.isEmpty) {
        _closeSockets();
        _isScanning = false;
        _continuousSession = false;
        notifyListeners();
        _setStatus('UDP protocol discovery sockets could not be opened. Trying the independent TCP subnet sweep…');
        onOperation?.call('Protocol discovery', interfaceName, 'Unavailable', 'No usable UDP discovery socket could be opened; TCP subnet scanning will still be attempted.');
        if (!_automaticSubnetSweepStarted) {
          _automaticSubnetSweepStarted = true;
          unawaited(_startAutomaticSubnetSweep(selectedInterfaces, _liveSessionGeneration));
        }
        return;
      }
      final interfaceCount = _sockets.length;
      _setStatus('Sending ONVIF, Oxita and SSDP/UPnP probes on $interfaceCount interface address(es)…');
      _timeout = Timer(const Duration(seconds: 6), () { if (generation == _discoveryGeneration) _finishDiscovery(); });
      if (!_automaticSubnetSweepStarted) {
        _automaticSubnetSweepStarted = true;
        unawaited(_startAutomaticSubnetSweep(selectedInterfaces, _liveSessionGeneration));
      }
    } on SocketException catch (error) {
      _closeSockets();
      _isScanning = false;
      _continuousSession = false;
      _devices.clear();
      _seenThisRun.clear();
      notifyListeners();
      _setStatus('Local network discovery failed: ${error.toString()}');
      onOperation?.call('Discovery', interfaceName, 'Failed', error.toString());
    } catch (error) {
      _closeSockets();
      _isScanning = false;
      _continuousSession = false;
      _devices.clear();
      _seenThisRun.clear();
      notifyListeners();
      _setStatus('Could not start discovery: $error');
      onOperation?.call('Discovery', interfaceName, 'Failed', error.toString());
    }
  }

  Future<void> _startAutomaticSubnetSweep(
    List<NetworkInterface> interfaces,
    int sessionGeneration,
  ) async {
    _isSubnetPlanning = true;
    notifyListeners();
    try {
      const channel = MethodChannel('com.oxita.camera_ip_search_mobile/local_network');
      final targets = <DiscoverySubnetTarget>[];
      final unavailable = <String>[];

      for (final interface in interfaces) {
        if (_disposed || sessionGeneration != _liveSessionGeneration || _cancelSubnet) return;
        try {
          final details = await channel.invokeMapMethod<String, dynamic>(
            'getNetworkInterfaceDetails',
            {'interfaceName': interface.name},
          );
          if (details == null) {
            unavailable.add(interface.name);
            continue;
          }
          final planned = DiscoverySubnetPlanner.fromNativeDetails(
            details,
            expectedInterfaceName: interface.name,
            interfaceAddresses: interface.addresses
                .where((address) => address.type == InternetAddressType.IPv4)
                .map((address) => address.address),
          );
          if (planned.isEmpty) {
            unavailable.add(interface.name);
          } else {
            targets.addAll(planned);
          }
        } on PlatformException catch (error) {
          unavailable.add('${interface.name}: ${error.message ?? error.code}');
        } on MissingPluginException {
          unavailable.add('${interface.name}: native subnet details are unavailable');
        } catch (error) {
          unavailable.add('${interface.name}: $error');
        }
      }

      if (_disposed || sessionGeneration != _liveSessionGeneration || _cancelSubnet) return;
      if (targets.isEmpty) {
        _lastSubnetScanSummary =
            'Automatic subnet scan unavailable: the OS did not provide a verified IPv4 prefix. '
            'Use Manual subnet scan with the correct interface CIDR. ${unavailable.join('; ')}';
        _setStatus(_lastSubnetScanSummary!);
        onOperation?.call(
          'Automatic subnet scan',
          _selectedInterfaceName,
          'Skipped',
          unavailable.isEmpty
              ? 'No eligible IPv4 subnet was exposed by the native interface provider.'
              : unavailable.join('; '),
        );
        return;
      }

      var completedTargets = 0;
      var totalCandidates = 0;
      var totalHostsScanned = 0;
      for (final target in targets) {
        if (_disposed || sessionGeneration != _liveSessionGeneration || _cancelSubnet) break;
        var targetPhaseChecks = 0;
        var targetCandidates = 0;
        await scanSubnet(
          target.localAddress,
          target.subnetMask,
          interfaceName: target.interfaceName,
          fullSubnet: false,
          preserveSessionHosts: true,
          includeDeepScan: false,
          onProgress: (completed, total, candidates) {
            targetPhaseChecks = completed;
            targetCandidates = candidates;
            if (!_disposed && sessionGeneration == _liveSessionGeneration) {
              _setStatus(
                'Automatic ${_subnetPhase.toLowerCase()} on ${target.interfaceName}: '
                '${target.localAddress.address}/${target.prefixLength} · '
                '$completed/$total host-phase checks · $candidates candidates · '
                'elapsed $subnetElapsedLabel.',
              );
            }
          },
        );
        totalHostsScanned += targetPhaseChecks;
        totalCandidates += targetCandidates;
        if (_cancelSubnet || _disposed || sessionGeneration != _liveSessionGeneration) break;
        completedTargets++;
      }

      if (_disposed || sessionGeneration != _liveSessionGeneration) return;
      if (_cancelSubnet) {
        _lastSubnetScanSummary =
            'Automatic subnet scan cancelled after $completedTargets subnet(s).';
      } else {
        _lastSubnetScanSummary =
            'Automatic subnet scan completed on $completedTargets/${targets.length} subnet(s); '
            '$totalHostsScanned fast host-phase check(s) completed and $totalCandidates unverified candidate(s) found. '
            '${totalCandidates == 0 ? 'No probed TCP service responded; filtered ports do not prove that the subnet is empty. ' : ''}'
            '${unavailable.isEmpty ? '' : 'Some interfaces were skipped: ${unavailable.join('; ')}'}';
      }
      _setStatus(_lastSubnetScanSummary!);
    } finally {
      _isSubnetPlanning = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> _openInterface(NetworkInterface interface, InternetAddress localAddress, int generation) async {
    RawDatagramSocket? socket;
    try {
      final openedSocket = await RawDatagramSocket.bind(localAddress, 0, reuseAddress: true);
      socket = openedSocket;
      if (generation != _discoveryGeneration) { openedSocket.close(); return; }
      openedSocket.broadcastEnabled = true;
      openedSocket.multicastHops = 1;
      try {
        openedSocket.joinMulticast(onvifGroup, interface);
      } catch (error) {
        // Some mobile builds (notably iOS without Apple's multicast entitlement)
        // cannot join multicast. Keep the socket alive for any permitted unicast
        // or project probe path and report the platform limitation.
        _setStatus('ONVIF multicast unavailable on ${interface.name}: $error');
      }
      final sequence = ++_sequence;
      _sockets.add(openedSocket);
      openedSocket.listen((event) {
        if (event != RawSocketEvent.read) return;
        Datagram? datagram;
        while ((datagram = openedSocket.receive()) != null) {
          _handleDatagram(datagram!, sequence, interface.name);
        }
      }, onError: (Object error) {
        _setStatus('Socket error on ${interface.name}: $error');
      });
      try {
        _sendOnvifProbe(openedSocket);
      } catch (error) {
        _setStatus('ONVIF multicast send unavailable on ${interface.name}: $error');
      }
      try {
        _sendProjectProbe(openedSocket, sequence);
      } catch (error) {
        _setStatus('Oxita UDP probe unavailable on ${interface.name}: $error');
      }
      try {
        _sendSsdpProbe(openedSocket);
      } catch (error) {
        _setStatus('SSDP/UPnP probe unavailable on ${interface.name}: $error');
      }
    } on SocketException catch (error) {
      if (socket != null) { _sockets.remove(socket); socket.close(); }
      _setStatus('Could not bind ${interface.name}: ${error.message}');
    } catch (error) {
      if (socket != null) { _sockets.remove(socket); socket.close(); }
      _setStatus('Could not initialize ${interface.name}: $error');
    }
  }

  void _sendOnvifProbe(RawDatagramSocket socket) {
    for (final payload in OnvifProbeBuilder.buildProbes()) {
      socket.send(utf8.encode(payload), onvifGroup, onvifPort);
    }
  }

  void _sendProjectProbe(RawDatagramSocket socket, int sequence) {
    final payload = jsonEncode({
      'magic': 'CAM_DISCOVER',
      'version': 1,
      'seq': sequence,
      'cmd': 'PROBE_REQUEST',
    });
    socket.send(utf8.encode(payload), InternetAddress('255.255.255.255'), projectPort);
  }

  void _sendSsdpProbe(RawDatagramSocket socket) {
    const probe = 'M-SEARCH * HTTP/1.1\r\n'
        'HOST: 239.255.255.250:1900\r\n'
        'MAN: "ssdp:discover"\r\n'
        'MX: 2\r\n'
        'ST: ssdp:all\r\n\r\n';
    socket.send(ascii.encode(probe), ssdpGroup, ssdpPort);
  }

  void _handleDatagram(Datagram datagram, int expectedSequence, String interfaceName) {
    if (datagram.data.length > 65507) return;
    final payload = utf8.decode(datagram.data, allowMalformed: true);
    if (payload.length <= 16 * 1024 && payload.toUpperCase().startsWith('HTTP/1.')) {
      final device = SsdpDiscoveryParser.parseResponse(datagram.data, datagram.address, interfaceName);
      if (device != null) _merge(device);
    } else if (payload.contains('CAM_DISCOVER')) {
      final device = parseProjectResponse(payload, expectedSequence, datagram.address, interfaceName);
      if (device != null) _merge(device);
    } else if (payload.contains('ProbeMatch')) {
      final device = parseOnvifResponse(payload, datagram.address, interfaceName);
      if (device != null) _merge(device);
    }
  }

  CameraDevice? parseProjectResponse(String payload, int expectedSequence,
      InternetAddress sender, String interfaceName) {
    try {
      if (utf8.encode(payload).length > 65507 || sender.type != InternetAddressType.IPv4) { return null; }
      final root = jsonDecode(payload);
      if (root is! Map<String, dynamic> ||
          root['magic'] != 'CAM_DISCOVER' ||
          root['version'] != 1 ||
          root['seq'] != expectedSequence ||
          root['cmd'] != 'PROBE_RESPONSE' ||
          root['device'] is! Map<String, dynamic>) { return null; }
      final device = root['device'] as Map<String, dynamic>;
      for (final key in ['mac', 'ipv4', 'netmask', 'gateway', 'dns', 'soc', 'firmware_version']) {
        if (device[key] != null && device[key] is! String) { return null; }
      }
      for (final key in ['http_port', 'rtsp_port']) {
        final value = device[key];
        if (value != null && (value is! num || value < 1 || value > 65535 || value % 1 != 0)) { return null; }
      }
      if (device['activated'] != null && device['activated'] is! bool) return null;
      if (device['dhcp'] != null && device['dhcp'] is! bool) return null;
      final mac = DeviceIdentityMatcher.formatMac(device['mac'] as String? ?? '');
      final advertisedIp = InternetAddress.tryParse(device['ipv4'] as String? ?? '');
      final usableAdvertised = advertisedIp != null && advertisedIp.type == InternetAddressType.IPv4 &&
          !advertisedIp.isLoopback && !advertisedIp.isMulticast &&
          advertisedIp.address != '0.0.0.0' && advertisedIp.address != '255.255.255.255';
      final senderIsUnconfigured = sender.address == '0.0.0.0';
      if (!senderIsUnconfigured && usableAdvertised && advertisedIp.address != sender.address) return null;
      final ip = senderIsUnconfigured ? (usableAdvertised ? advertisedIp.address : '') : sender.address;
      if (ip.isEmpty || ip == '0.0.0.0' || ip == '255.255.255.255') return null;
      return CameraDevice(
        id: mac.isNotEmpty ? mac : ip,
        ipAddress: ip,
        macAddress: mac,
        manufacturer: 'Oxita',
        model: (device['soc'] as String? ?? 'Model unknown').trim(),
        firmwareVersion: (device['firmware_version'] as String? ?? '').trim(),
        activationState: device['activated'] == true ? 'Activated' :
            device['activated'] == false ? 'Not activated' : 'Unknown',
        discoverySources: const ['Project UDP 9988'],
        interfaceName: interfaceName,
        lastSeen: DateTime.now(),
      );
    } catch (_) {
      return null;
    }
  }

  CameraDevice? parseOnvifResponse(String payload, InternetAddress sender, String interfaceName) {
    try {
      if (utf8.encode(payload).length > 65507 || sender.type != InternetAddressType.IPv4) return null;
      final document = XmlDocument.parse(payload);
      final probeMatches = document.descendants.where((node) => node is XmlElement && node.name.local == 'ProbeMatch');
      for (final match in probeMatches) {
        final elements = (match as XmlElement).descendants.whereType<XmlElement>();
        String textOf(String name) => elements
            .where((element) => element.name.local == name)
            .map((element) => element.innerText.trim())
            .firstWhere((value) => value.isNotEmpty, orElse: () => '');
        final endpoint = textOf('Address');
        final xaddrs = textOf('XAddrs');
        final scopes = textOf('Scopes');
        if (endpoint.isEmpty && xaddrs.isEmpty) continue;
        final xaddrParts = xaddrs.split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList();
        var serviceUrl = '';
        for (final candidate in xaddrParts) {
          final uri = Uri.tryParse(candidate);
          if (uri != null &&
              (uri.scheme == 'http' || uri.scheme == 'https') &&
              uri.host == sender.address &&
              uri.userInfo.isEmpty && uri.query.isEmpty && uri.fragment.isEmpty) {
            serviceUrl = uri.toString();
            break;
          }
        }
        var manufacturer = 'ONVIF device (manufacturer unknown)';
        var model = 'Model unknown';
        for (final scope in scopes.split(RegExp(r'\s+'))) {
          if (scope.startsWith('onvif://www.onvif.org/manufacturer/')) {
            manufacturer = Uri.decodeComponent(scope.substring('onvif://www.onvif.org/manufacturer/'.length));
          } else if (scope.startsWith('onvif://www.onvif.org/name/')) {
            model = Uri.decodeComponent(scope.substring('onvif://www.onvif.org/name/'.length));
          } else if (model == 'Model unknown' && scope.startsWith('onvif://www.onvif.org/hardware/')) {
            model = Uri.decodeComponent(scope.substring('onvif://www.onvif.org/hardware/'.length));
          }
        }
        return CameraDevice(
          id: endpoint.isNotEmpty ? endpoint : sender.address,
          ipAddress: sender.address,
          manufacturer: manufacturer,
          model: model,
          discoverySources: const ['ONVIF WS-Discovery'],
          interfaceName: interfaceName,
          onvifEndpoint: endpoint,
          deviceServiceUrl: serviceUrl,
          lastSeen: DateTime.now(),
        );
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  String _normalizedMac(String value) => DeviceIdentityMatcher.normalizeMac(value);

  String _storageKeyFor(CameraDevice device, {String? matchedKey}) {
    if (matchedKey != null) return matchedKey;
    final mac = _normalizedMac(device.macAddress);
    final ip = device.ipAddress.trim();
    final interfaceName = device.interfaceName.trim();
    final ipKey = ip.isNotEmpty && interfaceName.isNotEmpty
        ? 'interface:$interfaceName|$ip'
        : ip;
    final baseKey = mac.isNotEmpty
        ? mac
        : (ipKey.isNotEmpty ? ipKey : device.onvifEndpoint);
    if (baseKey.isEmpty || !_devices.containsKey(baseKey)) return baseKey;

    // A null match can be intentional when serial/vendor evidence conflicts.
    // Never reuse an occupied MAC/IP key after that decision.
    final discriminator = [
      mac,
      device.manufacturer.trim().toLowerCase(),
      device.serialNumber.trim().toLowerCase(),
      device.onvifEndpoint.trim().toLowerCase(),
      device.ipAddress.trim(),
    ].join('|');
    var uniqueKey = 'identity:$discriminator';
    var suffix = 1;
    while (_devices.containsKey(uniqueKey)) {
      uniqueKey = 'identity:$discriminator:$suffix';
      suffix++;
    }
    return uniqueKey;
  }

  String? _matchingKey(CameraDevice observation) {
    final mac = _normalizedMac(observation.macAddress);
    if (mac.isNotEmpty) {
      for (final entry in _devices.entries) {
        if (_normalizedMac(entry.value.macAddress) == mac &&
            !DeviceIdentityMatcher.hasConflictingSerialIdentity(entry.value, observation)) {
          return entry.key;
        }
      }
    }
    if (observation.onvifEndpoint.isNotEmpty) {
      for (final entry in _devices.entries) {
        final known = entry.value;
        final knownMac = _normalizedMac(known.macAddress);
        final conflict = mac.isNotEmpty && knownMac.isNotEmpty && mac != knownMac;
        if (!conflict &&
            !DeviceIdentityMatcher.hasConflictingSerialIdentity(known, observation) &&
            known.onvifEndpoint.toLowerCase() == observation.onvifEndpoint.toLowerCase()) {
          return entry.key;
        }
      }
    }
    if (_known(observation.serialNumber) && _known(observation.manufacturer)) {
      for (final entry in _devices.entries) {
        final known = entry.value;
        final knownMac = _normalizedMac(known.macAddress);
        final conflict = mac.isNotEmpty && knownMac.isNotEmpty && mac != knownMac;
        if (!conflict && _known(known.serialNumber) && known.serialNumber.toLowerCase() == observation.serialNumber.toLowerCase() &&
            known.manufacturer.toLowerCase() == observation.manufacturer.toLowerCase()) { return entry.key; }
      }
    }
    for (final entry in _devices.entries) {
      final known = entry.value;
      final knownMac = _normalizedMac(known.macAddress);
      final conflict = mac.isNotEmpty && knownMac.isNotEmpty && mac != knownMac;
      final knownInterface = known.interfaceName.trim();
      final observedInterface = observation.interfaceName.trim();
      final sameInterface = knownInterface.isEmpty ||
          observedInterface.isEmpty ||
          knownInterface == observedInterface;
      if (sameInterface &&
          !conflict &&
          !DeviceIdentityMatcher.hasConflictingSerialIdentity(known, observation) &&
          !(DeviceIdentityMatcher.hasStrongIdentity(known) &&
              DeviceIdentityMatcher.hasStrongIdentity(observation)) &&
          observation.ipAddress.isNotEmpty &&
          known.ipAddress == observation.ipAddress) {
        return entry.key;
      }
    }
    return null;
  }

  bool _known(String value) {
    final v = value.trim().toLowerCase();
    return v.isNotEmpty && v != 'n/a' && !v.contains('unknown') && !v.contains('unverified');
  }

  void _merge(CameraDevice incoming) {
    final matchedKey = _matchingKey(incoming);
    final key = _storageKeyFor(incoming, matchedKey: matchedKey);
    if (key.isEmpty) return;
    if (_isScanning && incoming.discoverySources.any((source) =>
        source == 'ONVIF WS-Discovery' || source == 'Project UDP 9988' ||
        source == 'SSDP/UPnP' || source == 'Local subnet TCP scan')) {
      _seenThisRun.add(key);
    }
    final existing = matchedKey == null ? null : _devices.remove(matchedKey);
    if (existing == null) {
      _devices[key] = incoming.copyWith(id: key);
    } else {
      final verified = !incoming.isCandidate &&
          incoming.discoverySources.any((s) => s == 'ONVIF WS-Discovery' ||
              s == 'ONVIF GetDeviceInformation' || s == 'Project UDP 9988');
      final networkRefreshed = incoming.discoverySources.contains('ONVIF GetNetworkInterfaces');
      final dnsRefreshed = incoming.discoverySources.contains('ONVIF GetDNS');
      final capsRefreshed = incoming.discoverySources.contains('ONVIF GetCapabilities');
      final addressChanged = verified && incoming.ipAddress.isNotEmpty &&
          incoming.ipAddress != existing.ipAddress;
      final clearOldNetwork = addressChanged;
      _devices[key] = existing.copyWith(
        id: key,
        userLabel: existing.userLabel.isNotEmpty ? existing.userLabel : incoming.userLabel,
        ipAddress: verified && incoming.ipAddress.isNotEmpty ? incoming.ipAddress : existing.ipAddress,
        macAddress: DeviceIdentityMatcher.normalizeMac(existing.macAddress).isEmpty &&
                DeviceIdentityMatcher.normalizeMac(incoming.macAddress).isNotEmpty
            ? incoming.macAddress
            : existing.macAddress,
        manufacturer: !_known(existing.manufacturer) && _known(incoming.manufacturer) ? incoming.manufacturer : existing.manufacturer,
        model: !_known(existing.model) && _known(incoming.model) ? incoming.model : existing.model,
        firmwareVersion: verified && incoming.firmwareVersion.isNotEmpty ? incoming.firmwareVersion : existing.firmwareVersion,
        hardwareId: !_known(existing.hardwareId) && _known(incoming.hardwareId)
            ? incoming.hardwareId
            : existing.hardwareId,
        serialNumber: !_known(existing.serialNumber) && _known(incoming.serialNumber)
            ? incoming.serialNumber
            : existing.serialNumber,
        activationState: verified && _known(incoming.activationState) ? incoming.activationState : existing.activationState,
        discoverySources: {...existing.discoverySources, ...incoming.discoverySources}.toList(),
        capabilities: capsRefreshed ? incoming.capabilities : {...existing.capabilities, ...incoming.capabilities}.toList(),
        interfaceName: networkRefreshed
            ? incoming.interfaceName
            : clearOldNetwork
                ? ''
                : verified && incoming.interfaceName.isNotEmpty
                    ? incoming.interfaceName
                    : existing.interfaceName,
        onvifEndpoint: verified && incoming.onvifEndpoint.isNotEmpty ? incoming.onvifEndpoint : existing.onvifEndpoint,
        deviceServiceUrl: addressChanged
            ? incoming.deviceServiceUrl
            : (verified && incoming.deviceServiceUrl.isNotEmpty
                ? incoming.deviceServiceUrl
                : existing.deviceServiceUrl),
        networkSummary: networkRefreshed
            ? incoming.networkSummary
            : clearOldNetwork
                ? ''
                : (existing.networkSummary.isEmpty ? incoming.networkSummary : existing.networkSummary),
        networkInterfaceToken: networkRefreshed
            ? incoming.networkInterfaceToken
            : clearOldNetwork
                ? ''
                : (existing.networkInterfaceToken.isEmpty ? incoming.networkInterfaceToken : existing.networkInterfaceToken),
        ipv4Address: networkRefreshed
            ? incoming.ipv4Address
            : clearOldNetwork
                ? ''
                : (existing.ipv4Address.isEmpty ? incoming.ipv4Address : existing.ipv4Address),
        ipv4SubnetMask: networkRefreshed
            ? incoming.ipv4SubnetMask
            : clearOldNetwork
                ? ''
                : (existing.ipv4SubnetMask.isEmpty ? incoming.ipv4SubnetMask : existing.ipv4SubnetMask),
        ipv4Gateway: networkRefreshed
            ? incoming.ipv4Gateway
            : clearOldNetwork
                ? ''
                : (existing.ipv4Gateway.isEmpty ? incoming.ipv4Gateway : existing.ipv4Gateway),
        ipv4DnsServer: dnsRefreshed
            ? incoming.ipv4DnsServer
            : networkRefreshed || clearOldNetwork
                ? ''
                : (existing.ipv4DnsServer.isEmpty ? incoming.ipv4DnsServer : existing.ipv4DnsServer),
        ipv4DhcpEnabled: networkRefreshed
            ? incoming.ipv4DhcpEnabled
            : clearOldNetwork
                ? false
                : existing.ipv4DhcpEnabled,
        ipv4ConfigurationKnown: networkRefreshed
            ? incoming.ipv4ConfigurationKnown
            : clearOldNetwork
                ? false
                : existing.ipv4ConfigurationKnown,
        isCandidate: verified ? false : existing.isCandidate,
        openPorts: (addressChanged
            ? incoming.openPorts.toList()
            : {...existing.openPorts, ...incoming.openPorts}.toList())..sort(),
        lastSeen: incoming.lastSeen ?? DateTime.now(),
        reachabilityStatus: addressChanged
            ? incoming.reachabilityStatus
            : (incoming.reachabilityCheckedAt.isNotEmpty
                ? incoming.reachabilityStatus
                : existing.reachabilityStatus),
        reachabilityCheckedAt: addressChanged
            ? incoming.reachabilityCheckedAt
            : (incoming.reachabilityCheckedAt.isNotEmpty
                ? incoming.reachabilityCheckedAt
                : existing.reachabilityCheckedAt),
        lastSuccessfulResponseAt: addressChanged
            ? incoming.lastSuccessfulResponseAt
            : (incoming.lastSuccessfulResponseAt.isNotEmpty
                ? incoming.lastSuccessfulResponseAt
                : existing.lastSuccessfulResponseAt),
      );
    }
    notifyListeners();
    final merged = _devices[key]!;
    if (merged.deviceServiceUrl.isNotEmpty && !merged.isCandidate &&
        !merged.discoverySources.contains('ONVIF GetDeviceInformation') &&
        !_refreshing.contains(key)) {
      unawaited(refreshDeviceInfo(merged));
    }
  }

  final Set<String> _refreshing = {};

  Future<void> refreshDeviceInfo(CameraDevice device) async {
    if (_disposed) return;
    final key = _matchingKey(device) ?? (device.macAddress.isNotEmpty ? device.macAddress : device.ipAddress);
    if (key.isEmpty || !_refreshing.add(key)) return;
    _setStatus('Refreshing ONVIF information for ${device.ipAddress}…');
    try {
      final generation = _discoveryGeneration;
      final updated = await _onvif.refresh(device);
      if (generation != _discoveryGeneration) return;
      _merge(updated);
      _setStatus('ONVIF information refreshed for ${device.ipAddress}.');
      onOperation?.call('Device information refresh', device.ipAddress, 'Completed', 'ONVIF identity, capabilities and available network details refreshed.');
    } on OnvifException catch (error) {
      _setStatus('ONVIF refresh failed for ${device.ipAddress}: ${error.message}');
      onOperation?.call('Device information refresh', device.ipAddress, 'Failed', error.message);
    } finally {
      _refreshing.remove(key);
    }
  }

  Future<String> factoryReset(CameraDevice device, {required String factoryDefaultType}) async {
    final message = await _onvif.factoryReset(device, factoryDefaultType: factoryDefaultType);
    _setStatus(message);
    onOperation?.call('Factory reset', device.ipAddress, 'Accepted', message);
    return message;
  }

  Future<OnvifWriteResult> setDhcp(CameraDevice device, {required bool enabled}) async {
    final result = await _onvif.setDhcp(device, enabled: enabled);
    if (result.verified) _merge(result.device);
    _setStatus(result.message);
    onOperation?.call('Configure DHCP', device.ipAddress,
        result.verified ? 'Verified' : 'Accepted; verification pending', result.message);
    return result;
  }

  Future<OnvifWriteResult> setDns(CameraDevice device, {required bool fromDhcp, List<String> servers = const []}) async {
    final result = await _onvif.setDns(device, fromDhcp: fromDhcp, servers: servers);
    if (result.verified) _merge(result.device);
    _setStatus(result.message);
    onOperation?.call('Configure DNS', device.ipAddress,
        result.verified ? 'Verified' : 'Not verified', result.message);
    return result;
  }

  Future<String> reboot(CameraDevice device) async {
    final message = await _onvif.reboot(device);
    _setStatus(message);
    onOperation?.call('Reboot camera', device.ipAddress, 'Accepted', message);
    return message;
  }

  Future<OnvifWriteResult> applyStaticIpv4(CameraDevice device, {
    required String address, required String subnetMask, String gateway = '',
  }) async {
    final result = await _onvif.applyStaticIpv4(device, address: address, subnetMask: subnetMask, gateway: gateway);
    _merge(result.device);
    _setStatus(result.message);
    return result;
  }

  Future<void> addManualDevice(String address) async {
    final value = address.trim();
    final parsed = InternetAddress.tryParse(value);
    final validIp = parsed != null &&
        !parsed.isLoopback &&
        !parsed.isMulticast &&
        parsed.address != '0.0.0.0' &&
        parsed.address != '255.255.255.255' &&
        parsed.address != '::';
    final hostname = value.endsWith('.') ? value.substring(0, value.length - 1) : value;
    final labels = hostname.split('.');
    final validHostname = hostname.isNotEmpty &&
        hostname.length <= 253 &&
        labels.every((label) =>
            label.isNotEmpty &&
            label.length <= 63 &&
            RegExp(r'^[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?$')
                .hasMatch(label));
    if (!validIp && !validHostname) {
      throw const FormatException(
        'Enter a valid IP address or hostname (for example, 192.168.1.100 or camera.local).',
      );
    }
    final normalized = parsed?.address ?? hostname.toLowerCase();
    _merge(CameraDevice(
      id: normalized,
      ipAddress: normalized,
      discoverySources: const ['Manual'],
      lastSeen: DateTime.now(),
    ));
  }

  String _subnetHostKey(String interfaceName, String sourceAddress, String address) =>
      '${interfaceName.trim()}|${sourceAddress.trim()}|${InternetAddress(address).address}';

  @visibleForTesting
  bool registerSubnetHostForScan(
    String address, {
    String interfaceName = '',
    String sourceAddress = '',
  }) =>
      _scannedSubnetHosts.add(_subnetHostKey(interfaceName, sourceAddress, address));

  Future<void> scanSubnet(InternetAddress localAddress, InternetAddress mask, {
    String interfaceName = '',
    bool fullSubnet = false,
    bool preserveSessionHosts = false,
    int maxHosts = 512,
    bool includeDeepScan = true,
    void Function(int completed, int total, int candidates)? onProgress,
  }) async {
    if (_disposed || _isSubnetScanning) return;
    if (!await _ensureLocalNetworkAccess()) {
      if (!_disposed) _setStatus('Local network permission is required to scan this subnet.');
      onOperation?.call('Subnet scan', interfaceName, 'Failed', 'Local network permission was not granted.');
      return;
    }
    if (_disposed) return;
    _cancelSubnet = false;
    if (!preserveSessionHosts) _scannedSubnetHosts.clear();
    if (localAddress.type != InternetAddressType.IPv4 || localAddress.isLoopback || localAddress.isMulticast) {
      throw const FormatException('A usable local IPv4 address is required.');
    }
    if (interfaceName.isNotEmpty) {
      final selected = (await NetworkInterface.list(
        type: InternetAddressType.IPv4, includeLoopback: false, includeLinkLocal: true,
      )).where((network) => network.name == interfaceName);
      if (selected.isEmpty || !selected.first.addresses.any((address) =>
          address.type == InternetAddressType.IPv4 && address.address == localAddress.address)) {
        throw const FormatException('The scan source address does not belong to the selected network interface.');
      }
    }
    final ip = localAddress.rawAddress;
    final maskBytes = mask.rawAddress;
    if (ip.length != 4 || maskBytes.length != 4) throw const FormatException('IPv4 only.');
    var network = 0, broadcast = 0, own = 0;
    for (var i = 0; i < 4; i++) {
      network = (network << 8) | (ip[i] & maskBytes[i]);
      broadcast = (broadcast << 8) | ((ip[i] & maskBytes[i]) | (~maskBytes[i] & 255));
      own = (own << 8) | ip[i];
    }
    final maskValue = (maskBytes[0] << 24) | (maskBytes[1] << 16) | (maskBytes[2] << 8) | maskBytes[3];
    final inverse = (~maskValue) & 0xffffffff;
    if (maskValue == 0 || maskValue == 0xffffffff || (inverse & (inverse + 1)) != 0) {
      throw const FormatException('Subnet mask must be a contiguous IPv4 mask from /1 through /30.');
    }
    final first = network + 1;
    final last = broadcast - 1;
    if (last < first) throw const FormatException('Invalid subnet.');
    final hostCount = last - first + 1;
    final scanLimit = maxHosts.clamp(1, 4096).toInt();
    if (hostCount > scanLimit && fullSubnet) {
      throw FormatException('Full subnet scans are limited to $scanLimit hosts. Increase the scan limit or use a bounded window.');
    }
    final scanAll = hostCount <= scanLimit;
    _isSubnetScanning = true;
    _expiryTimer ??= Timer.periodic(
      const Duration(seconds: 5),
      (_) => expireStaleDevices(),
    );
    var start = first;
    var end = last;
    if (!scanAll) {
      start = own - (scanLimit ~/ 2 - 1);
      end = start + scanLimit - 1;
      if (start < first) {
        start = first;
        end = start + scanLimit - 1;
      }
      if (end > last) {
        end = last;
        start = end - scanLimit + 1;
      }
    }
    final hosts = <int>[];
    var duplicateHostsSkipped = 0;
    for (var host = start; host <= end; host++) {
      if (host == own) continue;
      final address = InternetAddress.fromRawAddress(Uint8List.fromList([
        (host >> 24) & 255, (host >> 16) & 255, (host >> 8) & 255, host & 255,
      ]));
      final hostKey = _subnetHostKey(interfaceName, localAddress.address, address.address);
      if (!_scannedSubnetHosts.add(hostKey)) {
        duplicateHostsSkipped++;
        continue;
      }
      hosts.add(host);
    }
    var completed = 0;
    final candidateAddresses = <String>{};
    final stopwatch = Stopwatch()..start();
    _subnetStartedAt = DateTime.now();
    _subnetElapsed = Duration.zero;
    _subnetPhase = 'Fast discovery';
    _setStatus(scanAll
        ? 'Fast discovery: checking $hostCount usable local IPv4 hosts…'
        : 'Fast discovery: checking a bounded ${hosts.length}-host window…');

    Future<void> runPhase(List<int> ports, String phase) async {
      if (_cancelSubnet || _disposed) return;
      _subnetPhase = phase;
      _setStatus('$phase · 0/${hosts.length} hosts · 0 candidates · elapsed $subnetElapsedLabel');
      var phaseCompleted = 0;
      final tasks = <Future<void>>[];
      final semaphore = _AsyncSemaphore(includeDeepScan ? 16 : 32);
      for (final host in hosts) {
        final address = InternetAddress.fromRawAddress(Uint8List.fromList([
          (host >> 24) & 255, (host >> 16) & 255, (host >> 8) & 255, host & 255,
        ]));
        tasks.add(() async {
          await semaphore.acquire();
          try {
            final openPorts = _cancelSubnet || _disposed
                ? <int>[]
                : await probeTcpPorts(
                    address: address,
                    sourceAddress: localAddress,
                    ports: ports,
                    timeout: const Duration(milliseconds: 350),
                  );
            if (!_cancelSubnet && !_disposed && openPorts.isNotEmpty) {
              candidateAddresses.add(hostKey);
              _merge(CameraDevice(
                id: address.address,
                ipAddress: address.address,
                manufacturer: 'Unknown',
                model: 'Unverified network device',
                activationState: 'Unverified',
                discoverySources: const ['Local subnet TCP scan'],
                interfaceName: interfaceName,
                isCandidate: true,
                openPorts: openPorts,
                lastSeen: DateTime.now(),
              ));
            }
          } finally {
            phaseCompleted++;
            completed++;
            onProgress?.call(completed, hosts.length * (includeDeepScan ? 2 : 1), candidateAddresses.length);
            if (!_disposed) {
              _setStatus(
                '$phase · $phaseCompleted/${hosts.length} hosts · '
                '${formatSubnetCandidateCount(candidateAddresses)} candidates · elapsed $subnetElapsedLabel',
              );
            }
            semaphore.release();
          }
        }());
      }
      await Future.wait(tasks);
    }

    try {
      await runPhase(fastSubnetPorts, 'Fast discovery');
      if (includeDeepScan && !_cancelSubnet && !_disposed) {
        _subnetPhase = 'Deep scan';
        _setStatus(
          'Fast discovery complete · ${formatSubnetCandidateCount(candidateAddresses)} candidates · '
          'starting deep scan · elapsed $subnetElapsedLabel',
        );
        await runPhase(deepSubnetPorts, 'Deep scan');
      }
    } finally {
      _isSubnetScanning = false;
      stopwatch.stop();
      _subnetElapsed = stopwatch.elapsed;
      _subnetStartedAt = null;
    }
    final cancelled = _cancelSubnet;
    _subnetPhase = cancelled ? 'Cancelled' : 'Complete';
    _lastSubnetScanSummary = cancelled
        ? 'Subnet scan cancelled during $_subnetPhase after $completed phase check(s); ${formatSubnetCandidateCount(candidateAddresses)} candidate(s) found; $duplicateHostsSkipped overlapping host(s) were not rescanned.'
        : 'Subnet scan complete. ${formatSubnetCandidateCount(candidateAddresses)} unverified candidate(s) found; $completed phase check(s) completed across ${includeDeepScan ? 'fast and deep' : 'fast'} phases; $duplicateHostsSkipped overlapping host(s) were skipped in $subnetElapsedLabel.';
    _setStatus(_lastSubnetScanSummary!);
    onOperation?.call('Subnet scan', interfaceName.isNotEmpty ? interfaceName : _selectedInterfaceName, cancelled ? 'Cancelled' : 'Completed', '$completed ${includeDeepScan ? 'fast/deep' : 'fast'} host checks completed; ${formatSubnetCandidateCount(candidateAddresses)} unverified candidate(s) found in $subnetElapsedLabel.');
  }

  void cancelSubnetScan() { _cancelSubnet = true; _setStatus('Cancelling subnet scan…'); }

  Future<String> checkReachability(CameraDevice device) async {
    if (!await _ensureLocalNetworkAccess()) return 'Permission required';
    return _checkDevice(device);
  }

  Future<String> _checkDevice(CameraDevice device) async {
    const ports = [22, 23, 53, 80, 81, 135, 139, 443, 445, 515, 554, 631, 2869, 3389, 5000, 5001, 5357, 7547, 8000, 8001, 8080, 8081, 8443, 8554, 8899, 9000, 9100, 25001, 34567, 37777];
    InternetAddress? sourceAddress;
    final requestedInterface = _selectedInterfaceName.isNotEmpty
        ? _selectedInterfaceName
        : device.interfaceName;
    if (requestedInterface.isNotEmpty) {
      try {
        final interfaces = await NetworkInterface.list(
          type: InternetAddressType.IPv4, includeLoopback: false,
        );
        for (final network in interfaces) {
          if (network.name != requestedInterface) continue;
          for (final candidate in network.addresses) {
            if (candidate.type == InternetAddressType.IPv4 && !candidate.isLoopback) {
              sourceAddress = candidate;
              break;
            }
          }
          break;
        }
      } on SocketException {
        // The selected-interface request below fails closed without a source address.
      }
    }
    if (requestedInterface.isNotEmpty && sourceAddress == null) {
      return 'Interface unavailable';
    }
    for (final port in {...device.openPorts, ...ports}) {
      if (_cancelReachability || _disposed) return 'Cancelled';
      try {
        final socket = await Socket.connect(device.ipAddress, port,
          sourceAddress: sourceAddress,
          timeout: const Duration(milliseconds: 300));
        socket.destroy();
        return 'Reachable';
      } on SocketException {
        // Try next supported service port.
      } on TimeoutException {
        // Short bounded attempt keeps cancellation responsive.
      }
    }
    return _cancelReachability ? 'Cancelled' : 'No response';
  }

  Future<int> checkReachabilityBatch(
    List<CameraDevice> devices, {
    String interfaceName = '',
    void Function(int completed, int total, CameraDevice current)? onProgress,
  }) async {
    if (interfaceName.isNotEmpty) _selectedInterfaceName = interfaceName;
    if (!await _ensureLocalNetworkAccess()) {
      onOperation?.call('Reachability', '', 'Failed', 'Local network permission was not granted.');
      return 0;
    }
    _cancelReachability = false;
    var completed = 0;
    for (final device in devices) {
      if (_cancelReachability) break;
      onProgress?.call(completed, devices.length, device);
      final result = await _checkDevice(device);
      final checkedAt = DateTime.now().toIso8601String();
      if (result == 'Cancelled') break;
      _merge(device.copyWith(
        reachabilityStatus: result,
        reachabilityCheckedAt: checkedAt,
        lastSuccessfulResponseAt: result == 'Reachable' ? checkedAt : device.lastSuccessfulResponseAt,
      ));
      completed++;
      onProgress?.call(completed, devices.length, device);
    }
    final cancelled = _cancelReachability;
    _setStatus(cancelled
        ? 'Reachability check cancelled after $completed device(s).'
        : 'Reachability check complete for $completed device(s).');
    onOperation?.call('Reachability', '', cancelled ? 'Cancelled' : 'Completed', '$completed of ${devices.length} device(s) checked.');
    return completed;
  }

  void cancelReachability() {
    _cancelReachability = true;
    _setStatus('Cancelling reachability checks…');
  }

  Future<void> _acquireMulticastLock() async {
    if (!Platform.isAndroid) return;
    try {
      const channel = MethodChannel('com.oxita.camera_ip_search_mobile/local_network');
      await channel.invokeMethod<void>('acquireMulticastLock');
    } on PlatformException catch (error) {
      _setStatus('Android multicast lock unavailable: ${error.message ?? error.code}');
    } on MissingPluginException {
      _setStatus('Android platform runner is not initialized.');
    }
  }

  Future<bool> _ensureLocalNetworkAccess() async {
    if (!Platform.isAndroid) return true;
    try {
      const channel = MethodChannel('com.oxita.camera_ip_search_mobile/local_network');
      return await channel.invokeMethod<bool>('requestLocalNetworkPermission') ?? false;
    } on PlatformException catch (error) {
      _setStatus('Could not request local network permission: ${error.message ?? error.code}');
      return false;
    } on MissingPluginException {
      // Android runner must be generated with tool/bootstrap_platforms.sh.
      return false;
    }
  }

  @visibleForTesting
  void expireStaleDevices({DateTime? now}) {
    if (_disposed) return;
    final currentTime = now ?? DateTime.now();
    final expired = _devices.entries.where((entry) {
      final lastSeen = entry.value.lastSeen;
      if (lastSeen == null) return true;
      if (entry.value.isCandidate && isSubnetScanning) return false;
      final ttl = entry.value.isCandidate
          ? const Duration(minutes: 2)
          : const Duration(seconds: 20);
      return currentTime.difference(lastSeen) > ttl;
    }).map((entry) => entry.key).toList(growable: false);
    for (final key in expired) {
      _devices.remove(key);
    }
    if (expired.isNotEmpty) notifyListeners();
  }

  void _finishDiscovery() {
    _timeout = null;
    _isScanning = false;
    _closeSockets();
    expireStaleDevices(now: DateTime.now());
    _setStatus(isSubnetScanning
        ? 'Protocol discovery cycle complete. ${_devices.length} live device(s) reported; subnet TCP scanning is still running.'
        : _lastSubnetScanSummary == null
            ? 'Live scan cycle complete. ${_devices.length} device(s) currently responding.'
            : 'Live scan cycle complete. ${_devices.length} device(s) currently responding. $_lastSubnetScanSummary');
    onOperation?.call('Discovery', _selectedInterfaceName, 'Completed',
        '${_devices.length} live device(s) remain in this session.');
    notifyListeners();
    if (_continuousSession && !_disposed) {
      _refreshTimer?.cancel();
      _refreshTimer = Timer(const Duration(seconds: 2), () {
        if (!_disposed && _continuousSession && !_isScanning) {
          unawaited(startDiscovery(
            interfaceName: _selectedInterfaceName,
            continuous: true,
            preserveSession: true,
          ));
        }
      });
    }
  }

  Future<void> cancelDiscovery({bool notify = true}) async {
    if (_disposed) return;
    _discoveryGeneration++;
    _liveSessionGeneration++;
    _cancelSubnet = true;
    _scannedSubnetHosts.clear();
    _automaticSubnetSweepStarted = false;
    _lastSubnetScanSummary = null;
    _continuousSession = false;
    _refreshTimer?.cancel();
    _refreshTimer = null;
    _expiryTimer?.cancel();
    _expiryTimer = null;
    _onvif.cancelActive();
    _timeout?.cancel();
    _timeout = null;
    _isScanning = false;
    _closeSockets();
    if (notify) {
      final previousCount = _devices.length;
      _devices.clear();
      _seenThisRun.clear();
      notifyListeners();
      _setStatus('Live scan stopped. $previousCount device(s) cleared from this session.');
      onOperation?.call('Discovery', _selectedInterfaceName, 'Stopped', '$previousCount live device(s) cleared.');
    }
  }

  void _closeSockets() {
    if (Platform.isAndroid) {
      const channel = MethodChannel('com.oxita.camera_ip_search_mobile/local_network');
      unawaited(channel.invokeMethod<void>('releaseMulticastLock').catchError((Object _) {}));
    }
    for (final socket in _sockets) {
      socket.close();
    }
    _sockets.clear();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _liveSessionGeneration++;
    _cancelSubnet = true;
    _cancelReachability = true;
    _isScanning = false;
    _isSubnetScanning = false;
    _isSubnetPlanning = false;
    _continuousSession = false;
    _refreshTimer?.cancel();
    _expiryTimer?.cancel();
    _expiryTimer = null;
    _discoveryGeneration++;
    _timeout?.cancel();
    _onvif.cancelActive();
    _closeSockets();
    super.dispose();
  }
}

class _AsyncSemaphore {
  _AsyncSemaphore(this._limit);
  final int _limit;
  int _active = 0;
  final List<Completer<void>> _waiters = [];

  Future<void> acquire() async {
    if (_active < _limit) {
      _active++;
      return;
    }
    final waiter = Completer<void>();
    _waiters.add(waiter);
    await waiter.future;
  }

  void release() {
    if (_waiters.isNotEmpty) {
      _waiters.removeAt(0).complete();
    } else {
      _active--;
    }
  }
}
