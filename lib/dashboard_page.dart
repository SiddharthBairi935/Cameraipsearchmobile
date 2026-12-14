import 'dart:async';
import 'dart:convert';
import 'dart:io';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'models/camera_device.dart';
import 'models/operation_history_entry.dart';
import 'services/device_discovery_service.dart';
import 'services/device_classifier.dart';
import 'services/device_filter.dart';
import 'services/diagnostics_service.dart';
import 'services/onvif_device_service.dart';
import 'services/network_config_validator.dart';
import 'services/ip_assignment_planner.dart';
import 'services/ip_assignment_preflight.dart';
import 'services/batch_operation_service.dart';
import 'services/firmware_package_validator.dart';
import 'services/credential_vault.dart';
import 'services/operation_compatibility.dart';
import 'services/camera_web_endpoint_detector.dart';
import 'services/device_identity_matcher.dart';
import 'services/reachability_presentation.dart';
import 'services/initialization_readback.dart';
import 'services/initialization_engine.dart';
import 'services/safe_subnet_recovery.dart';
import 'services/local_data_store.dart';
import 'widgets/camera_setup_webview_page.dart';
import 'widgets/camera_live_view_page.dart';

class _FirmwareDigestSink implements Sink<Digest> {
  Digest? value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}

const red = Color(0xFFE04444), canvas = Color(0xFF17191C), surface = Color(0xFF24282D), muted = Color(0xFFB9BEC5);

class CameraIpSearchApp extends StatelessWidget {
  const CameraIpSearchApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Oxita Camera Device Manager', debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: canvas,
      visualDensity: VisualDensity.standard,
      fontFamily: 'Roboto',
      textTheme: const TextTheme(
        headlineSmall: TextStyle(fontSize: 23, fontWeight: FontWeight.w800, letterSpacing: -0.35),
        titleLarge: TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
        titleMedium: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        bodyLarge: TextStyle(fontSize: 14, height: 1.4),
        bodyMedium: TextStyle(fontSize: 13, height: 1.35),
        bodySmall: TextStyle(fontSize: 12, height: 1.35),
        labelLarge: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
      ),
      colorScheme: ColorScheme.fromSeed(seedColor: red, brightness: Brightness.dark, surface: surface),
      appBarTheme: AppBarTheme(
        backgroundColor: const Color(0xFF202429),
        foregroundColor: const Color(0xFFF4F4F4),
        elevation: 0,
        centerTitle: false,
        titleTextStyle: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, letterSpacing: -0.2),
        iconTheme: const IconThemeData(size: 22),
      ),
      cardTheme: CardThemeData(
        color: surface,
        elevation: 0,
        margin: const EdgeInsets.only(bottom: 9),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: Color(0xFF414141)),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: red,
          foregroundColor: Colors.white,
          minimumSize: const Size(0, 46),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: const Color(0xFFF1F1F1),
          minimumSize: const Size(0, 44),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
          side: const BorderSide(color: Color(0xFF626262)),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: const Color(0xFFFF8D98),
          textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: surface,
        indicatorColor: const Color(0xFF51272B),
        height: 68,
        labelTextStyle: const WidgetStatePropertyAll(TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
      ),
      dividerTheme: const DividerThemeData(color: Color(0xFF454545), thickness: 1, space: 22),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: const Color(0xFF1D1D1D),
        hintStyle: const TextStyle(color: Color(0xFFBDBDBD)),
        labelStyle: const TextStyle(color: Color(0xFFBDBDBD)),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(9), borderSide: const BorderSide(color: Color(0xFF626262))),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(9), borderSide: const BorderSide(color: Color(0xFF626262))),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: red, width: 1.4)),
      ),
    ),
    home: const DashboardPage(),
  );
}

class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key});
  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> with WidgetsBindingObserver {
  late final DeviceDiscoveryService discovery;
  late final OnvifDeviceService onvifService;
  late final InitializationEngine initializationEngine;
  final diagnostics = DiagnosticsService();
  static final localDataStore = LocalDataStore();
  List<CameraDevice> savedInventory = [];
  final credentialVault = CredentialVault();
  final batchRunner = BatchOperationRunner();
  List<OperationHistoryEntry> historyEntries = [];
  final search = TextEditingController();
  final selected = <String>{};
  List<NetworkInterface> interfaces = [];
  Map<String, dynamic>? nativeInterfaceDetails;
  int tab = 1;
  bool loading = true, checking = false, batchRunning = false;
  String batchProgress = '';
  String? interfaceName, focusedDeviceKey;
  String manufacturerFilter = 'All manufacturers', statusFilter = 'All statuses', deviceTypeFilter = 'All device types';
  String reachabilityProgress = '', subnetProgress = '';
  Timer? _inventoryPersistDebounce;
  String? localStoreWarning;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    onvifService = OnvifDeviceService(requestCredentials: _credentials);
    initializationEngine = InitializationEngine(
      InitializationAdapterRegistry([OnvifInitializationAdapter(onvifService)]),
    );
    discovery = DeviceDiscoveryService(
      onvifService: onvifService,
      onOperation: (operation, target, outcome, details) =>
          unawaited(_record(operation, target, outcome, details)),
    );
    discovery.addListener(_changed);
    unawaited(_load());
  }

  Future<OnvifCredentials?> _credentials(String host, String realm, String scheme, String endpoint) async {
    final user = TextEditingController();
    final pass = TextEditingController();
    List<CredentialAccount> savedAccounts = [];
    try {
      savedAccounts = await credentialVault.accountsFor(endpoint: endpoint, realm: realm, scheme: scheme);
      if (savedAccounts.isNotEmpty) {
        user.text = savedAccounts.first.username;
        pass.text = await credentialVault.readPassword(savedAccounts.first) ?? '';
      }
    } catch (error) {
      await diagnostics.log('warning', 'Secure credential lookup unavailable: $error');
    }
    if (!mounted) { user.dispose(); pass.dispose(); return null; }
    var remember = false;
    var selectedUsername = savedAccounts.isEmpty ? '' : savedAccounts.first.username;
    final value = await showDialog<({OnvifCredentials credentials, bool remember})>(
      context: context,
      builder: (context) => StatefulBuilder(builder: (context, setDialogState) => AlertDialog(
        title: const Text('Camera authentication'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('$scheme authentication requested by $host.'),
          if (savedAccounts.isNotEmpty)
            DropdownButtonFormField<String>(
              initialValue: selectedUsername, isExpanded: true,
              decoration: const InputDecoration(labelText: 'Saved account'),
              items: savedAccounts.map((a) => DropdownMenuItem(value: a.username, child: Text(a.username))).toList(),
              onChanged: (value) async {
                if (value == null) return;
                final account = savedAccounts.firstWhere((a) => a.username == value);
                final password = await credentialVault.readPassword(account);
                if (!context.mounted) return;
                setDialogState(() { selectedUsername = value; user.text = value; pass.text = password ?? ''; });
              },
            ),
          TextField(controller: user, decoration: const InputDecoration(labelText: 'Username'),
            onChanged: (value) => selectedUsername = value),
          TextField(controller: pass, obscureText: true, decoration: const InputDecoration(labelText: 'Password')),
          const SizedBox(height: 8),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero, value: remember,
            onChanged: (value) => setDialogState(() => remember = value ?? false),
            title: const Text('Remember on this device'),
            subtitle: const Text('Opt in to Android Keystore / iOS Keychain storage.'),
            controlAffinity: ListTileControlAffinity.leading,
          ),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, (
            credentials: OnvifCredentials(user.text.trim(), pass.text, realm: realm, scheme: scheme),
            remember: remember,
          )), child: const Text('Continue')),
        ],
      )),
    );
    user.dispose();
    if (value == null) { pass.dispose(); return null; }
    if (value.remember) {
      try {
        await credentialVault.save(endpoint: endpoint, realm: realm, scheme: scheme,
          username: value.credentials.username, password: value.credentials.password);
      } catch (error) {
        await diagnostics.log('warning', 'Secure credential save unavailable: $error');
        if (mounted) _msg('Secure storage is unavailable. These credentials will be used for this session only.');
      }
    }
    pass.dispose();
    return value.credentials;
  }

  Future<void> _manageSavedCredentials() async {
    List<CredentialAccount> accounts;
    try { accounts = await credentialVault.listAccounts(); }
    catch (error) { _msg('Could not access secure credential storage: $error'); return; }
    if (!mounted) {
        return;
      }
    await showDialog<void>(context: context,
      builder: (context) => StatefulBuilder(builder: (context, setDialogState) => AlertDialog(
        title: const Text('Saved camera credentials'),
        content: SizedBox(width: 520, child: accounts.isEmpty
          ? const Text('No camera credentials are saved on this device.')
          : ListView(shrinkWrap: true, children: accounts.map((account) => ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(account.username),
              subtitle: Text(account.endpoint, maxLines: 2, overflow: TextOverflow.ellipsis),
              trailing: IconButton(tooltip: 'Remove saved credential', icon: const Icon(Icons.delete_outline),
                onPressed: () async {
                  try {
                    await credentialVault.delete(account);
                    final refreshed = await credentialVault.listAccounts();
                    setDialogState(() => accounts = refreshed);
                  } catch (error) { if (mounted) _msg('Could not remove saved credential: $error'); }
                }),
            )).toList())),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
      )),
    );
  }

  Future<void> _load() async {
    List<NetworkInterface> found = [];
    try {
      found = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
        includeLinkLocal: true,
      );
    } catch (error) {
      await diagnostics.log('warning', 'Network interface enumeration failed: $error');
      if (mounted) _msg('Could not enumerate network interfaces. Saved local data will still be loaded.');
    }
    if (!mounted) return;
    setState(() {
      interfaces = found;
      interfaceName = '';
      loading = false;
    });
    await _loadNativeInterfaceDetails(interfaceName);

    final restoreWarnings = <String>[];
    try {
      final restoredInventory = await localDataStore.loadInventory();
      if (mounted) setState(() => savedInventory = restoredInventory);
    } catch (error) {
      restoreWarnings.add('saved inventory');
      await diagnostics.log('warning', 'Local inventory could not be restored: $error');
    }
    try {
      final restoredHistory = await localDataStore.loadHistory();
      if (mounted) setState(() => historyEntries = restoredHistory);
    } catch (error) {
      restoreWarnings.add('operation history');
      await diagnostics.log('warning', 'Local operation history could not be restored: $error');
    }
    if (mounted) {
      setState(() => localStoreWarning = restoreWarnings.isEmpty
          ? null
          : 'Could not load ${restoreWarnings.join(' and ')}. Original local files were preserved.');
    }
  }

  // Live observations remain session-scoped; saved inventory is persisted
  // separately after a short quiet period to avoid one disk write per probe.
  void _changed() {
    if (!mounted) {
        return;
      }
    final liveKeys = discovery.devices.map(_key).toSet();
    selected.removeWhere((key) => !liveKeys.contains(key));
    if (focusedDeviceKey != null && !liveKeys.contains(focusedDeviceKey)) {
      focusedDeviceKey = null;
    }
    setState(() {});
    _inventoryPersistDebounce?.cancel();
    _inventoryPersistDebounce = Timer(const Duration(milliseconds: 450), () {
      unawaited(_persistSavedInventory());
    });
  }

  Future<void> _persistSavedInventory() async {
    try {
      final merged = await localDataStore.mergeInventory(discovery.devices);
      if (mounted) setState(() => savedInventory = merged);
    } catch (error) {
      if (mounted) setState(() => localStoreWarning = 'Saved inventory could not be updated. The previous local file was preserved.');
      await diagnostics.log('warning', 'Local inventory save failed: $error');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      _inventoryPersistDebounce?.cancel();
      unawaited(_persistSavedInventory());
      if (discovery.isScanning || discovery.isLiveSession || discovery.isSubnetScanning) {
        unawaited(discovery.cancelDiscovery());
      }
      if (checking) discovery.cancelReachability();
    }
  }

  @override
  void dispose() { _inventoryPersistDebounce?.cancel(); WidgetsBinding.instance.removeObserver(this); discovery.removeListener(_changed); discovery.dispose(); search.dispose(); super.dispose(); }
  NetworkInterface? get activeInterface {
    for (final item in interfaces) {
      if (item.name == interfaceName) return item;
    }
    return null;
  }

  Future<void> _loadNativeInterfaceDetails(String? name) async {
    if (name == null || name.isEmpty) {
      if (mounted) setState(() => nativeInterfaceDetails = null);
      return;
    }
    try {
      final details = await const MethodChannel(
        'com.oxita.camera_ip_search_mobile/local_network',
      ).invokeMapMethod<String, dynamic>(
        'getNetworkInterfaceDetails',
        {'interfaceName': name},
      );
      if (mounted) setState(() => nativeInterfaceDetails = details);
    } catch (error) {
      if (mounted) {
        setState(() => nativeInterfaceDetails = {
          'available': false,
          'error': error.toString(),
        });
      }
      await diagnostics.log('warning', 'Native interface diagnostics unavailable: $error');
    }
  }

  List<Map<String, dynamic>> _nativeIpv4Addresses() {
    final raw = nativeInterfaceDetails?['addresses'];
    if (raw is! List) return const [];
    return raw.whereType<Map>().map((entry) => Map<String, dynamic>.from(entry)).where((entry) {
      final address = entry['address'];
      final prefix = entry['prefixLength'];
      return address is String && prefix is num && prefix >= 1 && prefix <= 32;
    }).toList(growable: false);
  }

  String _defaultSubnetCidr() {
    final network = activeInterface;
    if (network == null) return '';
    final nativeAddresses = _nativeIpv4Addresses();
    for (final address in network.addresses) {
      if (address.type != InternetAddressType.IPv4) continue;
      for (final details in nativeAddresses) {
        if (details['address'] == address.address) {
          final prefix = (details['prefixLength'] as num).toInt();
          if (prefix >= 1 && prefix <= 30) return '${address.address}/$prefix';
        }
      }
    }
    return '';
  }

  String _interfaceAddressSummary(NetworkInterface? network) {
    if (network == null) return 'All active IPv4 interfaces are included in discovery';
    final nativeAddresses = _nativeIpv4Addresses();
    return network.addresses.map((address) {
      final fields = <String>[address.address];
      for (final details in nativeAddresses) {
        if (details['address'] != address.address) continue;
        fields.add('/${details['prefixLength']}');
        final broadcast = details['broadcast'];
        if (broadcast is String && broadcast.isNotEmpty) fields.add('broadcast $broadcast');
        break;
      }
      return fields.join(' ');
    }).join(' · ');
  }

  List<String> _nativeStringList(String key) {
    final value = nativeInterfaceDetails?[key];
    if (value is! List) return const [];
    return value.whereType<String>().where((item) => item.isNotEmpty).toList(growable: false);
  }

  String _nativeRouteSummary() {
    final details = nativeInterfaceDetails;
    if (details == null) return 'Gateway and route diagnostics loading…';
    if (details['available'] != true) return 'Gateway and route diagnostics unavailable on this platform.';
    final gateway = details['defaultGateway'];
    final dns = _nativeStringList('dnsServers');
    final routes = details['routes'];
    final routeCount = routes is List ? routes.length : 0;
    final routeStatus = details['routeDetailsAvailable'] == true
        ? '$routeCount route(s) reported'
        : 'OS route table not exposed';
    final dhcp = details['dhcpState'] is String ? details['dhcpState'] as String : 'unknown';
    return 'Default gateway: ${gateway is String && gateway.isNotEmpty ? gateway : 'Not reported'}'
        ' · DNS: ${dns.isEmpty ? 'Not reported' : dns.join(', ')}'
        ' · DHCP: $dhcp · $routeStatus';
  }

  String _key(CameraDevice d) => d.macAddress.isNotEmpty ? d.macAddress : d.id;
  void _msg(String text) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text))); }

  Future<void> _record(String operation, String target, String outcome, String details) async {
    final entry = OperationHistoryEntry(
      id: DateTime.now().microsecondsSinceEpoch,
      occurredAt: DateTime.now().toUtc(),
      operation: operation,
      target: target,
      outcome: outcome,
      details: details,
    );
    if (mounted) {
      setState(() {
        historyEntries.insert(0, entry);
        if (historyEntries.length > 250) historyEntries.removeLast();
      });
    }
    try {
      await localDataStore.saveHistory(historyEntries);
    } catch (error) {
      if (mounted) setState(() => localStoreWarning = 'Operation history could not be saved. The previous local file was preserved.');
      await diagnostics.log('warning', 'Local operation history save failed: $error');
    }
    await diagnostics.log(outcome.toLowerCase() == 'failed' ? 'error' : 'info',
        '$operation | $target | $outcome | $details');
  }

  Future<void> _refreshHistory() async {
    try {
      final restored = await localDataStore.loadHistory();
      if (mounted) setState(() => historyEntries = restored);
    } catch (error) {
      if (mounted) _msg('Could not read saved operation history: $error');
    }
  }

  Future<void> _initializeCamera(CameraDevice device) async {
    if (discovery.isSubnetScanning) {
      _msg('Finish the active subnet scan before starting camera initialization.');
      return;
    }
    if (discovery.isScanning || discovery.isLiveSession) {
      await discovery.cancelDiscovery();
    }

    // Run the same adapter-selection and capability-assessment workflow used
    // by the initialization subsystem. Unknown/non-ONVIF devices remain eligible
    // for their documented camera web setup path.
    final assessment = await initializationEngine.assess(device);
    final target = assessment.device;
    await _record(
      'Initialization capability assessment',
      target.ipAddress,
      assessment.status.name,
      'Adapter: ${assessment.adapterId.isEmpty ? 'none' : assessment.adapterId}; '
      'verified reads: ${assessment.verifiedReadOperations.isEmpty ? 'none' : assessment.verifiedReadOperations.join(', ')}; '
      'limitations: ${assessment.limitations.join(' | ')}',
    );

    // Probe actual HTTP(S) responses instead of assuming that an open TCP
    // port serves a browser UI. TLS validation remains enabled; redirects
    // are resolved only when they stay on this camera host (without downgrade).
    final endpoint = await CameraWebEndpointDetector().detect(
      host: target.ipAddress,
      observedPorts: target.openPorts,
    );
    if (endpoint == null) {
      await _record('Device initialization', target.ipAddress, 'No web endpoint',
          'No validated HTTP(S) setup endpoint responded. The device may still expose standard protocol operations; browser-based activation is unavailable.');
      _msg('No HTTP(S) setup page responded. Reopen device details to use any available ONVIF network-management operations; otherwise use the camera manufacturer\'s documented setup method. Initialization remains unverified.');
      return;
    }
    final uri = endpoint.uri;
    final hasStrongIdentity = DeviceIdentityMatcher.hasStrongIdentity(target);
    if (!mounted) {
        return;
      }
    final proceed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Setup preflight'),
        content: Text(
          'Oxita found a responding camera setup page. Review the target before opening it.\n\n'
          'Device: ${target.ipAddress}\n'
          'Manufacturer / model: ${target.manufacturer} / ${target.model}\n'
          'Network interface: ${target.interfaceName.isEmpty ? (interfaceName ?? 'All active interfaces') : target.interfaceName}\n'
          'Observed TCP ports: ${target.openPorts.isEmpty ? 'Not reported' : target.openPorts.join(', ')}\n'
          'Capability status: ${assessment.status.name}\n'
          'Protocol adapter: ${assessment.adapterId.isEmpty ? 'No matching adapter' : assessment.adapterId}\n'
          'Verified ONVIF reads: ${assessment.verifiedReadOperations.isEmpty ? 'None' : assessment.verifiedReadOperations.join(', ')}\n'
          'Activation probe: ${assessment.activationProbeStatus.name}\n'
          'Activation verified: ${assessment.activationVerified ? 'Yes' : 'No'}\n'
          'Limitations: ${assessment.limitations.join(' | ')}\n'
          'Setup URL: $uri\n'
          'Connection security: ${uri.scheme.toUpperCase()}\n'
          '${uri.scheme == 'http' ? 'Warning: HTTP is unencrypted. Camera page contents and credentials may be visible to other devices on the network. Continue only on a trusted local network.\n\n' : 'HTTPS protects the connection when the camera certificate is trusted. A self-signed certificate requires a separate one-time confirmation.\n\n'}'
          'The camera will perform its own documented activation. Oxita will not guess credentials or mark activation successful just because this page opens.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton.icon(onPressed: () => Navigator.pop(context, true),
            icon: const Icon(Icons.open_in_browser), label: const Text('Open camera setup')),
        ],
      ),
    );
    if (proceed != true || !mounted) {
      return;
    }

    final completed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => CameraSetupWebViewPage(
          uri: uri,
          title: 'Camera setup · ${target.ipAddress}',
        ),
      ),
    );
    await _record(
      'Device initialization',
      target.ipAddress,
      completed == true ? 'Setup page completed' : 'Verification pending',
      completed == true
          ? 'The in-app camera setup surface was closed by the user. Device-side activation still requires independent verification.'
          : 'The in-app camera setup surface was closed without requesting post-setup verification.',
    );
    if (completed != true || !mounted) return;

    CameraDevice? matched;
    var verificationTimedOut = false;
    for (var round = 1; round <= 3 && matched == null; round++) {
      if (!mounted) {
        return;
      }
      if (mounted) {
        setState(() => reachabilityProgress =
            'Post-setup verification · discovery attempt $round of 3');
      }
      await discovery.startDiscovery(
        interfaceName: interfaceName ?? '',
        continuous: false,
        // The first attempt starts a fresh session and its subnet sweep.
        // Later attempts must preserve that sweep while restarting protocol
        // discovery; otherwise startDiscovery rejects them as overlapping.
        preserveSession: round > 1,
      );
      for (var tick = 0; tick < 60 && discovery.isScanning; tick++) {
        await Future.delayed(const Duration(milliseconds: 200));
        if (!mounted) {
        return;
      }
      }
      if (discovery.isScanning) {
        await discovery.cancelDiscovery();
        verificationTimedOut = true;
        break;
      }

      // Give late multicast responses a short grace period before deciding
      // that the camera has not reappeared on this interface.
      await Future.delayed(const Duration(seconds: 2));
      final candidates = discovery.devices.where((candidate) =>
          candidate.discoverySources.any((source) => source.startsWith('ONVIF'))).take(16).toList();
      for (final candidate in candidates) {
        if (!mounted) {
        return;
      }
        final isIdentityCandidate = DeviceIdentityMatcher.matches(target, candidate) ||
            (candidate.ipAddress == target.ipAddress &&
                candidate.interfaceName == target.interfaceName);
        if (!isIdentityCandidate) {
          continue;
        }
        try {
          await discovery.refreshDeviceInfo(candidate);
        } catch (error) {
          await diagnostics.log('warning',
              'Post-setup identity refresh failed for ${candidate.ipAddress}: $error');
        }
      }

      if (hasStrongIdentity) {
        for (final candidate in discovery.devices) {
          if (DeviceIdentityMatcher.matchesStrongIdentity(target, candidate)) {
            matched = candidate;
            break;
          }
        }
      } else {
        // Same-IP rediscovery is reachability evidence only, not physical identity.
        for (final candidate in discovery.devices) {
          if (candidate.ipAddress == target.ipAddress &&
              candidate.interfaceName == target.interfaceName) {
            matched = candidate;
            break;
          }
        }
      }
      if (matched == null && round < 3) {
        _msg('Camera not matched yet. Retrying discovery on the selected interface…');
        await Future.delayed(const Duration(milliseconds: 1200));
      }
    }
    if (mounted) setState(() => reachabilityProgress = '');

    if (matched == null) {
      await _record('Device initialization verification', target.ipAddress,
          verificationTimedOut ? 'Timed out' : 'Not verified',
          hasStrongIdentity
              ? 'No rediscovered device matched the selected camera by MAC address or serial number plus manufacturer after up to three discovery attempts.'
              : 'The IP did not reappear after up to three discovery attempts; no strong identity evidence was available.');
      _msg('The camera could not be verified after setup. Initialization remains unverified.');
      return;
    }

    await discovery.refreshDeviceInfo(matched);
    if (!hasStrongIdentity) {
      await _record('Device initialization verification', matched.ipAddress, 'Reachability only',
          'The same IP responded on the selected interface, but no stable MAC or serial-number/manufacturer pair was available. Physical identity, network read-back and activation remain unverified.');
      _msg('The IP is reachable again. Add or refresh stable identity information before treating the device as initialized.');
      return;
    }

    final refreshed = discovery.devices.firstWhere(
      (candidate) => DeviceIdentityMatcher.matchesStrongIdentity(target, candidate),
      orElse: () => matched!,
    );
    final readback = InitializationReadback.compare(target, refreshed);
    await _record(
      'Device initialization network read-back',
      refreshed.ipAddress,
      readback.hasComparableFields ? 'Read-back captured' : 'Read-back incomplete',
      readback.summary,
    );
    await _record('Device initialization verification', matched.ipAddress, 'Identity matched',
        'Fresh discovery matched the selected camera by MAC address, stable ONVIF endpoint, or serial number plus manufacturer. Activation status is not inferred from identity alone.');
    _msg('Camera identity matched at ${matched.ipAddress}. Review its reported activation state; initialization is not automatically marked complete.');
  }

  List<String> get manufacturerOptions {
    final byNormalizedName = <String, String>{};
    for (final device in discovery.devices) {
      final name = device.manufacturer.trim();
      final normalized = name.toLowerCase();
      if (name.isEmpty || normalized == 'unknown' || normalized == 'oxita' ||
          normalized == 'onvif device (manufacturer unknown)') {
        continue;
      }
      byNormalizedName.putIfAbsent(normalized, () => name);
    }
    final vendors = byNormalizedName.values.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    final options = <String>['All manufacturers', ...vendors, 'ONVIF devices', 'Oxita devices', 'Other / unknown'];
    if (!options.contains(manufacturerFilter)) {
      options.insert(1, manufacturerFilter);
    }
    return options;
  }

  Future<void> _openLiveView(CameraDevice device) async {
    Uri? initialStreamUri;
    String initialUsername = '';
    String initialPassword = '';
    final hasOnvif = device.discoverySources.any(
      (source) => source.toLowerCase().startsWith('onvif'),
    );
    if (hasOnvif && device.deviceServiceUrl.isNotEmpty) {
      try {
        initialStreamUri = await onvifService.getStreamUri(device);
        discovery.updateDevice(
          device.copyWith(
            discoverySources: {...device.discoverySources, 'ONVIF GetStreamUri'}.toList(),
          ),
        );
        final credentials = onvifService.sessionCredentialsFor(device);
        initialUsername = credentials?.username ?? '';
        initialPassword = credentials?.password ?? '';
      } on OnvifException catch (error) {
        if (mounted) _msg('Automatic ONVIF stream discovery was unavailable: ${error.message}. Enter the camera RTSP path manually.');
      } catch (error) {
        if (mounted) _msg('Could not request an ONVIF stream URI: $error. You can enter the RTSP path manually.');
      }
    }
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => CameraLiveViewPage(
        device: device,
        initialStreamUri: initialStreamUri,
        initialUsername: initialUsername,
        initialPassword: initialPassword,
      ),
    ));
  }

  Future<void> _refreshDevice(CameraDevice device) async {
    try {
      await discovery.refreshDeviceInfo(device);    } catch (error) {
      _msg('Device refresh failed: $error');
    }
  }

  List<CameraDevice> get visible => discovery.devices.where((d) {
    final q = search.text.trim().toLowerCase();
    final match = q.isEmpty || [d.ipAddress,d.macAddress,d.manufacturer,d.model,d.serialNumber,d.hardwareId,d.userLabel,d.firmwareVersion].any((v)=>v.toLowerCase().contains(q));
    final hasOnvif = d.discoverySources.any(
      (source) => source.toLowerCase().startsWith('onvif'),
    );
    final oxitaDevice = isOxitaDevice(d);
    final vendor = switch (manufacturerFilter) {
      'All manufacturers' => true,
      'ONVIF devices' => hasOnvif,
      'Oxita devices' => oxitaDevice,
      'Other / unknown' => !hasOnvif && !oxitaDevice,
      _ => d.manufacturer.trim().toLowerCase() == manufacturerFilter.trim().toLowerCase(),
    };
    final classification = DeviceClassifier.classify(d);
    final typeMatch = deviceTypeFilter == 'All device types' || classification.key == deviceTypeFilter.toLowerCase();
    final status = switch (statusFilter) {
      'Online' => isDeviceOnline(d),
      'Offline' => !isDeviceOnline(d),
      'Not reachable' => ReachabilityPresentation.isNotReachable(d.reachabilityStatus),
      'Activated' => d.activationState == 'Activated',
      'Not activated' => d.activationState == 'Not activated',
      'Unverified candidates' => d.isCandidate,
      _ => true,
    };
    return match && vendor && status && typeMatch;
  }).toList();

  Future<void> _discover() async {
    if (discovery.isScanning || discovery.isLiveSession || discovery.isSubnetScanning) {
      await discovery.cancelDiscovery();
      return;
    }
    // A live Discover scan is always multi-interface. The interface selector
    // is used by explicit single-subnet tools, not to silently exclude Wi-Fi
    // or Ethernet from the main camera discovery action.
    await discovery.startDiscovery(interfaceName: '');
  }

  Future<String?> _ask(String title, String label, {String initial = '', String hint = ''}) async {
    final c = TextEditingController(text: initial);
    final value = await showDialog<String>(context: context, builder: (context) => AlertDialog(
      title: Text(title), content: TextField(controller: c, autofocus: true, decoration: InputDecoration(labelText: label, hintText: hint)),
      actions: [TextButton(onPressed: ()=>Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: ()=>Navigator.pop(context,c.text.trim()), child: const Text('Continue'))]));
    c.dispose(); return value;
  }

  Future<void> _manual() async {
    final value = await _ask('Add device manually','Camera IP address or hostname',hint:'192.168.1.100 or camera.local');
    if (value == null || !mounted) return;
    try {
      await discovery.addManualDevice(value);
      await _record('Manual device entry', value, 'Completed', 'Added to the current live session only.');
    } on FormatException catch(e) {
      await _record('Manual device entry', value, 'Failed', e.message);
      _msg(e.message);
    }
  }

  Future<void> _subnet() async {
    if (discovery.isSubnetScanning) { discovery.cancelSubnetScan(); return; }
    final value = await _ask('Scan selected subnet','Selected interface IPv4 / prefix',initial:_defaultSubnetCidr(),hint:'192.168.1.20/24');
    if (value == null || !mounted) return;
    try {
      final p = value.split('/'), ip = InternetAddress.tryParse(p.first), prefix = p.length == 2 ? int.tryParse(p[1]) : null;
      if (activeInterface == null) throw const FormatException('Select an active network interface first.');
      if (ip == null || ip.type != InternetAddressType.IPv4 || ip.isLoopback || ip.isMulticast || prefix == null || prefix < 1 || prefix > 30) throw const FormatException('Enter a valid IPv4 CIDR, e.g. 192.168.1.20/24.');
      if (!activeInterface!.addresses.any((a) => a.address == ip.address)) throw const FormatException('The CIDR address must belong to the selected network interface.');
      final m = (0xffffffff << (32-prefix)) & 0xffffffff;
      final mask = InternetAddress.fromRawAddress(Uint8List.fromList([(m>>24)&255,(m>>16)&255,(m>>8)&255,m&255]));
      await discovery.scanSubnet(ip,mask,interfaceName: interfaceName ?? '',onProgress:(done,total,candidates){ if(mounted)setState(()=>subnetProgress='${discovery.subnetPhase} · $done/$total host checks · $candidates candidates · ${discovery.subnetElapsedLabel}'); });
      if(mounted)setState(()=>subnetProgress='');
    } on FormatException catch(e) {
      if (mounted) setState(() => subnetProgress = '');
      await _record('Subnet scan', interfaceName ?? '', 'Failed', e.message);
      _msg(e.message);
    } catch (error) {
      if (mounted) setState(() => subnetProgress = '');
      await _record('Subnet scan', interfaceName ?? '', 'Failed', error.toString());
      _msg('Subnet scan failed: $error');
    }
  }

  Future<void> _reachability() async {
    if (checking) { discovery.cancelReachability(); return; }
    final targets = selected.isEmpty ? visible : discovery.devices.where((d)=>selected.contains(_key(d))).toList();
    if (targets.isEmpty) { _msg('Add or discover devices first.'); return; }
    setState(()=>checking=true);
    final count = await discovery.checkReachabilityBatch(
      targets, interfaceName: interfaceName ?? '',
      onProgress:(done,total,d){if(mounted)setState(()=>reachabilityProgress='Reachability: $done/$total · ${d.ipAddress}');},
    );
    if(mounted)setState(() { checking=false; reachabilityProgress=''; selected.clear(); });
    _msg('Checked $count device(s).');
  }

  Future<void> _rename(CameraDevice d) async {
    final value = await _ask('Rename device label','Device label',initial:d.userLabel,hint:'Front gate camera');
    if(value != null && mounted) {
      discovery.updateDevice(d.copyWith(userLabel:value));
      await _record('Device label', d.ipAddress, 'Completed', 'Local device label updated.');
    }
  }

  Future<void> _export() async {
    final exportDevices = List<CameraDevice>.unmodifiable(discovery.devices);
    final rows = <List<String>>[
      ['IP ADDRESS','DESCRIPTION','MANUFACTURER','MODEL','MAC','FIRMWARE','STATUS','SOURCE','SERIAL','HARDWARE ID','REACHABILITY','INTERFACES','CAPABILITIES','OPEN PORTS','CAMERA IPV4','MASK','GATEWAY','DNS','DHCP','ONVIF ENDPOINT','SERVICE URL'],
      ...exportDevices.map((d)=>[d.ipAddress,d.userLabel,d.manufacturer,d.model,d.macAddress,d.firmwareVersion,d.activationState,d.discoverySources.join('; '),d.serialNumber,d.hardwareId,d.reachabilityStatus,d.networkSummary,d.capabilities.join('; '),d.openPorts.join('; '),d.ipv4Address,d.ipv4SubnetMask,d.ipv4Gateway,d.ipv4DnsServer,d.ipv4DhcpEnabled.toString(),d.onvifEndpoint,d.deviceServiceUrl])
    ];
    String field(String v)=>'"${v.replaceAll('"','""')}"';
    final dir=await getTemporaryDirectory(), file=File('${dir.path}/oxita-camera-live-scan.csv');
    await file.writeAsString('\uFEFF${rows.map((r)=>r.map(field).join(',')).join('\r\n')}\r\n',flush:true);
    await SharePlus.instance.share(ShareParams(files: [XFile(file.path)], text:'Oxita live camera scan results'));
    await _record('Live scan export', 'oxita-camera-live-scan.csv', 'Prepared', '${exportDevices.length} device row(s) from the current live scan exported.');
  }

  Future<void> _previewStaticIpv4(CameraDevice d) async {
    if (!d.ipv4ConfigurationKnown || d.networkInterfaceToken.isEmpty) {
      _msg('Refresh this camera first. A verified ONVIF interface token and current IPv4 details are required.');
      return;
    }
    final ip = TextEditingController(text: d.ipv4Address);
    final mask = TextEditingController(text: d.ipv4SubnetMask);
    final gateway = TextEditingController(text: d.ipv4Gateway);
    final values = await showDialog<List<String>>(context: context, builder: (context) => AlertDialog(
      title: const Text('Preview static IPv4'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Text('Current camera IP: ${d.ipAddress}', style: const TextStyle(color: muted)),
        TextField(controller: ip, decoration: const InputDecoration(labelText: 'Proposed IPv4 address')),
        TextField(controller: mask, decoration: const InputDecoration(labelText: 'Subnet mask')),
        TextField(controller: gateway, decoration: const InputDecoration(labelText: 'Gateway (optional)')),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, [ip.text, mask.text, gateway.text]), child: const Text('Validate preview')),
      ],
    ));
    ip.dispose(); mask.dispose(); gateway.dispose();
    if (values == null) return;
    final error = NetworkConfigValidator.validateStaticIpv4(
      address: values[0], subnetMask: values[1], gateway: values[2],
    );
    if (error != null) { _msg(error); return; }
    final proposed = InternetAddress.tryParse(values[0]);
    if (proposed != null) {
      final reserved = <String>{};
      for (final network in interfaces) {
        for (final address in network.addresses) { if (address.type == InternetAddressType.IPv4) reserved.add(address.address); }
      }
      for (final other in discovery.devices) {
        if (_key(other) == _key(d)) continue;
        if (other.ipAddress.isNotEmpty) reserved.add(other.ipAddress);
        if (other.ipv4Gateway.isNotEmpty) reserved.add(other.ipv4Gateway);
        if (other.ipv4DnsServer.isNotEmpty) reserved.add(other.ipv4DnsServer);
      }
      if (reserved.contains(proposed.address) && proposed.address != d.ipAddress) {
        _msg('The proposed address is already reserved by a local interface or another live device, gateway or DNS server.');
        return;
      }
    }
    if (!mounted) {
        return;
      }
    await _record('Static IPv4 preview', d.ipAddress, 'Validated', 'Local validation passed for proposed address ${values[0]}; no camera request was sent.');
    if (!mounted) {
        return;
      }
    await showDialog<void>(context: context, builder: (context) => AlertDialog(
      title: const Text('Static IPv4 preview'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        _detail('Current IP', d.ipAddress),
        _detail('Proposed IP', values[0]),
        _detail('Subnet mask', values[1]),
        _detail('Gateway', values[2].isEmpty ? 'Unchanged' : values[2]),
        _detail('Interface token', d.networkInterfaceToken),
        const SizedBox(height: 8),
        const Text('The values passed local validation. No ONVIF request was sent and the camera has not been changed. DNS is not modified by this operation.', style: TextStyle(color: muted, fontSize: 12)),
      ]),
      actions: [FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
    ));
  }

  Future<void> _help() async {
    await showDialog<void>(context: context, builder: (context) => AlertDialog(
      title: const Text('Camera Device Manager help'),
      content: const SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Discovery', style: TextStyle(fontWeight: FontWeight.w800)),
        Text('ONVIF WS-Discovery and Oxita Contract B run on the selected local IPv4 interface. Discovery may not find every camera on segmented networks.'),
        SizedBox(height: 10),
        Text('Subnet scan', style: TextStyle(fontWeight: FontWeight.w800)),
        Text('The bounded TCP scan finds candidate hosts. An open port is reachability evidence, not proof of camera identity or ONVIF support.'),
        SizedBox(height: 10),
        Text('Device information', style: TextStyle(fontWeight: FontWeight.w800)),
        Text('Refresh device info queries the camera ONVIF service. Authentication credentials are session-only.'),
        SizedBox(height: 10),
        Text('Network configuration', style: TextStyle(fontWeight: FontWeight.w800)),
        Text('Static IPv4 changes require a verified ONVIF interface token. Preview validates values without sending a request. Applying may interrupt connectivity; there is no automatic rollback.'),
        SizedBox(height: 10),
        Text('Camera maintenance', style: TextStyle(fontWeight: FontWeight.w800)),
        Text('ONVIF reboot requests require explicit confirmation. Factory reset remains disabled until exact-model/firmware support and recovery behavior are verified. Activation, NVR channels and firmware flashing are unavailable.'),
        SizedBox(height: 10),
        Text('Bulk IPv4', style: TextStyle(fontWeight: FontWeight.w800)),
        Text('Desktop main supports sequential bulk static IPv4 assignment after a complete preview and per-camera conflict checks. Mobile keeps execution blocked unless a platform probe can positively establish that each address is clear; unknown is never treated as free.'),
      ])),
      actions: [FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
    ));
  }

  Future<void> _configureDhcp(CameraDevice device) async {
    if (!device.ipv4ConfigurationKnown || device.networkInterfaceToken.isEmpty) {
      _msg('Refresh the camera first to obtain a verified ONVIF interface token.'); return;
    }
    final enabled = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: const Text('Configure DHCP'),
      content: Text('Change DHCP to ${device.ipv4DhcpEnabled ? 'disabled' : 'enabled'} on ${device.ipAddress}? The app will read the interface state back before updating the current live device view. The camera may disconnect if its address changes.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, null), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, !device.ipv4DhcpEnabled), child: const Text('Confirm')),
      ],
    ));
    if (enabled == null || !mounted) return;
    try {
      final result = await discovery.setDhcp(device, enabled: enabled);
      await _record('Configure DHCP', device.ipAddress,
          result.verified ? 'Verified' : 'Accepted; verification pending', result.message);
      _msg(result.message);
    } on OnvifException catch (error) {
      await _record('Configure DHCP', device.ipAddress, 'Failed', error.message); _msg(error.message);
    } catch (error) { _msg('DHCP configuration failed: $error'); }
  }

  Future<void> _configureDns(CameraDevice device) async {
    final useDhcp = ValueNotifier<bool>(false);
    final primary = TextEditingController(text: device.ipv4DnsServer);
    final secondary = TextEditingController();
    final values = await showDialog<List<String>>(context: context, builder: (context) => AlertDialog(
      title: const Text('Configure DNS'),
      content: SingleChildScrollView(child: ValueListenableBuilder<bool>(
        valueListenable: useDhcp,
        builder: (context, value, _) => Column(mainAxisSize: MainAxisSize.min, children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero, title: const Text('Use DNS from DHCP'),
            value: value, onChanged: (next) => useDhcp.value = next,
          ),
          TextField(controller: primary, enabled: !value, decoration: const InputDecoration(labelText: 'Primary IPv4 DNS')),
          TextField(controller: secondary, enabled: !value, decoration: const InputDecoration(labelText: 'Secondary IPv4 DNS (optional)')),
        ]),
      )),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, [useDhcp.value ? 'dhcp' : 'manual', primary.text.trim(), secondary.text.trim()]), child: const Text('Review')),
      ],
    ));
    useDhcp.dispose(); primary.dispose(); secondary.dispose();
    if (values == null || !mounted) return;
    final fromDhcp = values[0] == 'dhcp';
    final servers = [values[1], values[2]].where((v) => v.isNotEmpty).toList();
    if (!fromDhcp) {
      final validation = NetworkConfigValidator.validateDnsServers(servers);
      if (validation != null) { _msg(validation); return; }
    }
    final confirmed = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: const Text('Confirm DNS change'),
      content: Text('Apply ${fromDhcp ? 'DHCP-provided DNS' : servers.join(' and ')} to ${device.ipAddress}? The app will read the DNS configuration back.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Apply DNS')),
      ],
    ));
    if (confirmed != true || !mounted) return;
    try {
      final result = await discovery.setDns(device, fromDhcp: fromDhcp, servers: servers);
      await _record('Configure DNS', device.ipAddress, 'Verified', result.message); _msg(result.message);
    } on OnvifException catch (error) {
      await _record('Configure DNS', device.ipAddress, 'Failed', error.message); _msg(error.message);
    } catch (error) { _msg('DNS configuration failed: $error'); }
  }

  Future<void> _rebootCamera(CameraDevice device) async {
    final confirmed = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: const Text('Reboot camera?'),
      content: Text('Send ONVIF SystemReboot to ${device.ipAddress}? Video and network connectivity will be interrupted. The app cannot guarantee when the camera will return.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        FilledButton(style: FilledButton.styleFrom(backgroundColor: red),
          onPressed: () => Navigator.pop(context, true), child: const Text('Reboot camera')),
      ],
    ));
    if (confirmed != true || !mounted) return;
    try {
      final message = await discovery.reboot(device);
      await _record('Reboot camera', device.ipAddress, 'Accepted', message); _msg(message);
    } on OnvifException catch (error) {
      await _record('Reboot camera', device.ipAddress, 'Failed', error.message); _msg(error.message);
    } catch (error) { _msg('Reboot request failed: $error'); }
  }

  Future<void> _staticIp(CameraDevice d) async {
    if (!d.ipv4ConfigurationKnown || d.networkInterfaceToken.isEmpty) { _msg('No verified matching ONVIF interface token.'); return; }
    final ip=TextEditingController(text:d.ipv4Address), mask=TextEditingController(text:d.ipv4SubnetMask), gw=TextEditingController(text:d.ipv4Gateway);
    final values=await showDialog<List<String>>(context:context,builder:(context)=>AlertDialog(
      title:const Text('Static IPv4 configuration'),
      content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
        Text('Camera ${d.ipAddress} · interface token ${d.networkInterfaceToken}',style:const TextStyle(color:muted)),
        TextField(controller:ip,decoration:const InputDecoration(labelText:'IPv4 address')),
        TextField(controller:mask,decoration:const InputDecoration(labelText:'Subnet mask')),
        TextField(controller:gw,decoration:const InputDecoration(labelText:'Gateway (optional)')),
        const SizedBox(height:8),const Text('The camera may disconnect. There is no automatic rollback.',style:TextStyle(color:Color(0xFFE6B45D),fontSize:12)),
      ])),
      actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(context,[ip.text,mask.text,gw.text]),child:const Text('Review'))]));
    ip.dispose();mask.dispose();gw.dispose();
    if(values==null || !mounted)return;
    final validation = NetworkConfigValidator.validateStaticIpv4(address: values[0], subnetMask: values[1], gateway: values[2]);
    if (validation != null) { _msg(validation); return; }
    final proposed = InternetAddress.tryParse(values[0]);
    final reserved = <String>{...interfaces.expand((n)=>n.addresses.where((a)=>a.type==InternetAddressType.IPv4).map((a)=>a.address))};
    for (final other in discovery.devices) {
      if (_key(other) == _key(d)) continue;
      if (other.ipAddress.isNotEmpty) reserved.add(other.ipAddress);
      if (other.ipv4Gateway.isNotEmpty) reserved.add(other.ipv4Gateway);
      if (other.ipv4DnsServer.isNotEmpty) reserved.add(other.ipv4DnsServer);
    }
    if (proposed != null && proposed.address != d.ipAddress && reserved.contains(proposed.address)) {
      _msg('Address is already used by a local interface or another live device, gateway or DNS server.');
      return;
    }
    // Single-device writes must use the same fail-closed live conflict policy
    // as bulk assignment. "Unknown" is not equivalent to "clear".
    if (proposed != null && proposed.address != d.ipAddress) {
      final probe = await _probeIpv4Conflict(proposed.address);
      if (probe.state != IpAddressProbeState.clear) {
        final reason = probe.state == IpAddressProbeState.conflict
            ? 'The proposed address is already responding on the selected network.'
            : 'The app cannot safely determine whether the proposed address is free on this platform.';
        _msg('$reason Static IP change blocked. ${probe.evidence}');
        await _record('Static IPv4 preflight', proposed.address, 'Blocked', probe.evidence);
        return;
      }
    }
    if (!mounted) {
        return;
      }
    final ok=await showDialog<bool>(context:context,builder:(context)=>AlertDialog(
      title:const Text('Confirm network change'),
      content:Text('Apply ${values[0]} / ${values[1]} to ${d.ipAddress}? The app will verify the new IP before updating the current live device view.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(context,false),child:const Text('Go back')),
        FilledButton(onPressed:()=>Navigator.pop(context,true),child:const Text('Apply'))]));
    if(ok!=true || !mounted)return;
    try {
      final result=await discovery.applyStaticIpv4(d,address:values[0],subnetMask:values[1],gateway:values[2]);
      await _record('Static IPv4', d.ipAddress, result.verified ? 'Verified' : 'Not verified', result.message);
      _msg(result.message);
    } on OnvifException catch(e) {
      await _record('Static IPv4', d.ipAddress, 'Failed', e.message);
      _msg(e.message);
    }
  }

  Future<void> _batchRefresh() async {
    if (batchRunning) {
      batchRunner.cancel();
      if (mounted) setState(() => batchProgress = 'Cancellation requested…');
      return;
    }
    final targets = selected.isEmpty
        ? visible
        : discovery.devices.where((d) => selected.contains(_key(d))).toList();
    if (targets.isEmpty) {
      _msg('Select or discover at least one device first.');
      return;
    }
    final preflight = const BatchOperationPreflight().build(
      targets, DeviceBatchOperation.readDeviceInformation,
    );
    final blocked = preflight.where((r) => r.state != BatchTargetState.ready).length;
    if (blocked == targets.length) {
      _msg('No selected device has a verified ONVIF read adapter. Review device identity and discovery evidence.');
      return;
    }
    setState(() { batchRunning = true; batchProgress = 'Preparing ${targets.length} device(s)…'; });
    await _record('Batch preflight', 'Device information', 'Prepared',
        '${targets.length - blocked} ready; $blocked blocked. Sequential execution only.');
    try {
      final results = await batchRunner.start(
        devices: targets,
        operation: DeviceBatchOperation.readDeviceInformation,
        handler: (device, _) async {
          if (mounted) setState(() => batchProgress = 'Refreshing ${device.ipAddress} · ${batchRunner.completedCount + 1}/${batchRunner.totalCount}');
          try {
            await discovery.refreshDeviceInfo(device);
            await _record('Batch device information', device.ipAddress, 'Completed', 'ONVIF information refresh completed.');
            return null;
          } catch (error) {
            await _record('Batch device information', device.ipAddress, 'Failed', error.toString());
            return error.toString();
          }
        },
      );
      final succeeded = results.where((r) => r.state == BatchTargetState.succeeded).length;
      final failed = results.length - succeeded;
      await _record('Batch device information', 'Selected devices', 'Completed',
          '$succeeded succeeded; $failed skipped or failed.');
      if (mounted) _msg('Batch refresh finished: $succeeded succeeded, $failed skipped or failed.');
    } catch (error) {
      await _record('Batch device information', 'Selected devices', 'Failed', error.toString());
      if (mounted) _msg('Batch refresh failed: $error');
    } finally {
      if (mounted) setState(() { batchRunning = false; batchProgress = ''; selected.clear(); });
    }
  }

  Future<IpAddressProbeResult> _probeIpv4Conflict(String address) async {
    if (Platform.isIOS) {
      return const IpAddressProbeResult(IpAddressProbeState.unknown,
        'No validated iOS interface-scoped conflict-probe backend is available.');
    }
    try {
      final result = await const MethodChannel(
        'com.oxita.camera_ip_search_mobile/local_network',
      ).invokeMapMethod<String, dynamic>('probeIpv4Conflict', {
        'address': address,
        'interfaceName': interfaceName ?? '',
      });
      final state = result?['state'] as String? ?? 'unknown';
      final evidence = result?['evidence'] as String? ?? 'No probe evidence returned.';
      return IpAddressProbeResult(
        state == 'conflict' ? IpAddressProbeState.conflict : IpAddressProbeState.unknown,
        evidence,
      );
    } catch (error) {
      return IpAddressProbeResult(IpAddressProbeState.unknown,
        'Platform conflict probe unavailable: $error');
    }
  }

  Future<void> _previewIpAssignmentPlan() async {
    final targets = discovery.devices.where((d) => selected.contains(_key(d))).toList();
    if (targets.isEmpty) {
      _msg('Select at least one camera in Devices before creating an assignment plan.');
      return;
    }
    if (targets.length > 256) {
      _msg('Bulk IPv4 is limited to 256 cameras per operation.');
      return;
    }
    final start = TextEditingController();
    final end = TextEditingController();
    final mask = TextEditingController(text: '255.255.255.0');
    final values = await showDialog<List<String>>(context: context, builder: (context) => AlertDialog(
      title: const Text('Plan multi-camera IPv4 addresses'),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text('Sequential operation for ${targets.length} selected camera(s). Each camera is checked immediately before its own write.', style: const TextStyle(color: muted, fontSize: 12)),
        TextField(controller: start, decoration: const InputDecoration(labelText: 'Range start')),
        TextField(controller: end, decoration: const InputDecoration(labelText: 'Range end')),
        TextField(controller: mask, decoration: const InputDecoration(labelText: 'Subnet mask')),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, [start.text.trim(), end.text.trim(), mask.text.trim()]), child: const Text('Build plan')),
      ],
    ));
    start.dispose(); end.dispose(); mask.dispose();
    if (values == null || !mounted) return;
    try {
      final reserved = _reservedIpv4Addresses();
      final plan = IpAssignmentPlanner.build(
        startAddress: values[0], endAddress: values[1], subnetMask: values[2],
        selectedDevices: targets.map((d) => IpAssignmentTarget(deviceId: d.id, currentAddress: d.ipAddress)).toList(),
        reservedAddresses: reserved,
      );
      final preflight = await const IpAssignmentPreflight().evaluate(
        plan: plan.targets, inventoryAddresses: reserved, probe: _probeIpv4Conflict,
      );
      final ready = preflight.where((r) => r.state == IpAssignmentPreflightState.ready).length;
      final allReady = ready == plan.targets.length;
      final report = preflight.map((r) =>
        '${r.target.currentAddress} → ${r.target.proposedAddress}\n${r.state.name}: ${r.message}').join('\n\n');
      await _record('IP assignment plan', 'Selected devices', 'Previewed',
          '${plan.targets.length} proposed address(es); $ready passed preflight. No changes sent.');
      if (!mounted) {
        return;
      }
      final apply = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
        title: const Text('Assignment plan · preflight'),
        content: SizedBox(width: 560, child: SingleChildScrollView(child: SelectableText(
          '$report\n\n${allReady
            ? 'All targets passed the current preflight. The app will repeat the address check immediately before each sequential camera write. There is no automatic rollback if a camera disconnects.'
            : 'Execution is blocked. Every target must have a verified clear result. An unknown/no-response result is not proof that an address is free.'}',
          style: const TextStyle(fontSize: 12, height: 1.45),
        ))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Close')),
          if (allReady)
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: red),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Confirm sequential assignment'),
            ),
        ],
      ));
      if (apply != true || !mounted) return;
      await _applyIpAssignmentPlan(plan, targets);
    } on FormatException catch (error) {
      await _record('IP assignment plan', 'Selected devices', 'Failed', error.message);
      _msg(error.message);
    } catch (error) {
      await _record('IP assignment plan', 'Selected devices', 'Failed', error.toString());
      _msg('Could not build assignment plan: $error');
    }
  }

  Set<String> _reservedIpv4Addresses() {
    final reserved = <String>{};
    for (final device in discovery.devices) {
      if (device.ipAddress.isNotEmpty) reserved.add(device.ipAddress);
      if (device.ipv4Gateway.isNotEmpty) reserved.add(device.ipv4Gateway);
      if (device.ipv4DnsServer.isNotEmpty) reserved.add(device.ipv4DnsServer);
    }
    for (final network in interfaces) {
      for (final address in network.addresses) {
        if (address.type == InternetAddressType.IPv4) reserved.add(address.address);
      }
    }
    return reserved;
  }

  Future<void> _applyIpAssignmentPlan(IpAssignmentPlan plan, List<CameraDevice> originalTargets) async {
    var succeeded = 0;
    var blocked = 0;
    var failed = 0;
    for (var index = 0; index < plan.targets.length; index++) {
      final target = plan.targets[index];
      CameraDevice? device;
      for (final candidate in discovery.devices) {
        if (candidate.id == target.deviceId) {
          device = candidate;
          break;
        }
      }
      if (device == null) {
        for (final candidate in originalTargets) {
          if (candidate.id == target.deviceId) {
            device = candidate;
            break;
          }
        }
      }
      final targetDevice = device;      if (targetDevice == null || !targetDevice.ipv4ConfigurationKnown || targetDevice.networkInterfaceToken.isEmpty) {
        blocked++;
        await _record('Bulk static IPv4', target.currentAddress, 'Blocked',
          'A current device record with a verified ONVIF interface token is required.');
        continue;
      }
      if (mounted) {
        setState(() {
          batchRunning = true;
          batchProgress = 'Rechecking ${target.proposedAddress} · ${index + 1}/${plan.targets.length}';
        });
      }
      final latestReserved = _reservedIpv4Addresses()
        ..remove(targetDevice.ipAddress);
      final check = await const IpAssignmentPreflight().evaluate(
        plan: [target],
        inventoryAddresses: latestReserved,
        probe: _probeIpv4Conflict,
      );
      if (check.single.state != IpAssignmentPreflightState.ready) {
        blocked++;
        await _record('Bulk static IPv4', target.currentAddress, 'Blocked',
          'Last-moment conflict check: ${check.single.message}');
        continue;
      }
      if (mounted) {
        setState(() => batchProgress =
          'Configuring ${targetDevice.ipAddress} → ${target.proposedAddress} · ${index + 1}/${plan.targets.length}');
      }
      try {
        final result = await discovery.applyStaticIpv4(
          targetDevice, address: target.proposedAddress, subnetMask: plan.subnetMask,
        );
        if (result.verified) {
          succeeded++;
          await _record('Bulk static IPv4', target.currentAddress, 'Verified', result.message);
        } else {
          failed++;
          await _record('Bulk static IPv4', target.currentAddress, 'Partial', result.message);
        }
      } on OnvifException catch (error) {
        failed++;
        await _record('Bulk static IPv4', target.currentAddress, 'Failed', error.message);
      } catch (error) {
        failed++;
        await _record('Bulk static IPv4', target.currentAddress, 'Failed', error.toString());
      }
    }
    await _record('Bulk static IPv4 batch', 'Selected cameras', 'Finished',
      '$succeeded verified; $blocked blocked by preflight; $failed failed or partially applied. No automatic rollback is available.');
    if (mounted) {
      setState(() { batchRunning = false; batchProgress = ''; selected.clear(); });
      _msg('Bulk IPv4 finished: $succeeded verified, $blocked blocked, $failed failed/partial.');
    }
  }

  Future<void> _validateFirmwareCandidate(CameraDevice device) async {
    final manifestPick = await FilePicker.pickFiles(
      type: FileType.custom, allowedExtensions: ['json'],
    );
    if (manifestPick.isEmpty || !mounted) return;
    final packagePick = await FilePicker.pickFiles(type: FileType.any);
    if (packagePick.isEmpty || !mounted) return;
    final manifestFile = manifestPick.single;
    final packageFile = packagePick.single;
    try {
      final manifestBytes = await manifestFile.readAsBytes();
      if (manifestBytes.isEmpty || manifestBytes.length > 1024 * 1024) throw const FormatException('Manifest could not be read or exceeds the 1 MiB limit.');
      final decoded = jsonDecode(utf8.decode(manifestBytes));
      if (decoded is! Map<String, dynamic>) throw const FormatException('Manifest must be a JSON object.');
      final manifest = FirmwarePackageManifest.fromJson(decoded);
      final series = TextEditingController();
      final revision = TextEditingController();
      final region = TextEditingController();
      if (!mounted) {
        return;
      }
      final targetValues = await showDialog<List<String>>(context: context, builder: (context) => AlertDialog(
        title: const Text('Confirm camera hardware identity'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          _detail('Vendor', device.manufacturer), _detail('Model', device.model),
          TextField(controller: series, decoration: const InputDecoration(labelText: 'Product series (verify from label)')),
          TextField(controller: revision, decoration: const InputDecoration(labelText: 'Hardware revision (verify from label)')),
          TextField(controller: region, decoration: const InputDecoration(labelText: 'Region (verify from label)')),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, [series.text.trim(), revision.text.trim(), region.text.trim()]), child: const Text('Validate candidate')),
        ],
      ));
      series.dispose(); revision.dispose(); region.dispose();
      if (targetValues == null || !mounted) return;
      final packageLengthOnDisk = await packageFile.length();
      if (packageLengthOnDisk == null || packageLengthOnDisk <= 0) throw const FormatException('Firmware package is empty or its size could not be determined.');
      if (packageLengthOnDisk > 64 * 1024 * 1024) throw const FormatException('For safety, candidate validation is limited to 64 MiB per package on mobile.');
      final stream = packageFile.readAsByteStream();
      final digestSink = _FirmwareDigestSink();
      final digestInput = sha256.startChunkedConversion(digestSink);
      var packageLength = 0;
      await for (final chunk in stream) {
        packageLength += chunk.length;
        if (packageLength > 64 * 1024 * 1024) {
          digestInput.close();
          throw const FormatException('Firmware package exceeds the 64 MiB mobile validation limit.');
        }
        digestInput.add(chunk);
      }
      digestInput.close();
      final actualHash = digestSink.value?.toString();
      if (actualHash == null) throw const FormatException('Could not calculate the firmware package digest.');
      final result = FirmwarePackageValidator.validateCandidateHash(
        manifest: manifest,
        target: FirmwareDeviceIdentity(vendor: device.manufacturer, productSeries: targetValues[0],
          model: device.model, hardwareRevision: targetValues[1], region: targetValues[2]),
        packageLength: packageLength,
        actualSha256: actualHash,
      );
      await _record('Firmware candidate validation', device.ipAddress,
        result.candidateValidated ? 'Candidate validated' : 'Rejected',
        '${packageFile.name}: ${result.message}');
      if (!mounted) {
        return;
      }
      await showDialog<void>(context: context, builder: (context) => AlertDialog(
        title: Text(result.candidateValidated ? 'Candidate integrity matched' : 'Candidate rejected'),
        content: Text('${packageFile.name}\n\n${result.message}\n\nThis validates metadata and SHA-256 only. It does not verify a vendor signature, authorize installation or enable flashing.'),
        actions: [FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
      ));
    } catch (error) {
      await _record('Firmware candidate validation', device.ipAddress, 'Failed', error.toString());
      _msg('Firmware candidate validation failed: $error');
    }
  }

  Future<void> _details(CameraDevice d) async {
    focusedDeviceKey = _key(d);
    final classification = DeviceClassifier.classify(d);
    final canLiveView = classification.key == 'camera' || d.openPorts.contains(554);
    final canConfigure = d.ipv4ConfigurationKnown && d.networkInterfaceToken.isNotEmpty;
    final canReboot = d.discoverySources.any((source) => source.startsWith('ONVIF')) && d.deviceServiceUrl.isNotEmpty;
    final deviceHistory = historyEntries.where((entry) =>
      entry.target.contains(d.ipAddress) || (d.userLabel.isNotEmpty && entry.target.contains(d.userLabel))).toList();
    await showModalBottomSheet<void>(
      context: context, isScrollControlled: true, useSafeArea: true,
      backgroundColor: surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
      builder: (sheetContext) => SizedBox(
        height: MediaQuery.sizeOf(sheetContext).height * .88,
        child: DefaultTabController(
          length: 3,
          child: Column(children: [
            const SizedBox(height: 10),
            Container(width: 38, height: 4, decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(4))),
            Padding(padding: const EdgeInsets.fromLTRB(16, 12, 8, 8), child: Row(children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(d.userLabel.isEmpty ? d.ipAddress : d.userLabel,
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                Text('${d.ipAddress} · ${d.manufacturer} · ${d.model}',
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: muted, fontSize: 11)),
              ])),
              IconButton(onPressed: () => Navigator.pop(sheetContext), icon: const Icon(Icons.close)),
            ])),
            const TabBar(tabs: [
              Tab(icon: Icon(Icons.info_outline), text: 'Details'),
              Tab(icon: Icon(Icons.tune), text: 'Configure'),
              Tab(icon: Icon(Icons.history), text: 'History'),
            ]),
            Expanded(child: TabBarView(children: [
              ListView(padding: const EdgeInsets.all(16), children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: _statusPill(
                    d.isCandidate ? 'Unverified candidate' : _reachabilityLabel(d.reachabilityStatus),
                    d.isCandidate ? const Color(0xFFE6B45D) : _reachabilityColor(d.reachabilityStatus),
                  ),
                ),
                const SizedBox(height: 10),
                ...[
                  ['Device type', DeviceClassifier.classify(d).label],
                  ['Confidence', DeviceClassifier.classify(d).confidenceLabel],
                  ['MAC',d.macAddress],['Serial number',d.serialNumber],['Hardware ID',d.hardwareId],
                  ['Firmware',d.firmwareVersion],['Activation',d.activationState],
                  ['Interface',d.interfaceName],['Sources',d.discoverySources.join(', ')],
                  ['Last seen',d.lastSeen?.toLocal().toString() ?? ''],
                  ['Reachability',_reachabilityLabel(d.reachabilityStatus)],['Checked at',d.reachabilityCheckedAt],
                  ['ONVIF endpoint',d.onvifEndpoint],['Service URL',d.deviceServiceUrl],
                  ['Capabilities',d.capabilities.join(', ')],['Network interfaces',d.networkSummary],
                  ['Camera IPv4',d.ipv4Address],['Subnet mask',d.ipv4SubnetMask],
                  ['Gateway',d.ipv4Gateway],['DNS',d.ipv4DnsServer],
                  ['DHCP',d.ipv4ConfigurationKnown ? (d.ipv4DhcpEnabled ? 'Enabled' : 'Disabled') : 'Unknown'],
                  ['Open TCP ports',d.openPorts.join(', ')],
                ].map((e) => _detail(e[0], e[1])),
                if (_isNotReachable(d.reachabilityStatus)) Card(
                  color: const Color(0xFF3B2025),
                  child: Padding(padding: const EdgeInsets.all(14), child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(children: [Icon(Icons.warning_amber_rounded, color: Color(0xFFFF858F), size: 19), SizedBox(width: 8), Text('How to make this device reachable', style: TextStyle(color: Color(0xFFFFA0A7), fontWeight: FontWeight.w800))]),
                      const SizedBox(height: 8),
                      const Text('1. Confirm camera power and PoE, then check Ethernet link/activity lights.\n2. Select the network interface connected to the camera.\n3. Verify the camera IP and that your phone/PC is on a compatible subnet.\n4. Check duplicate IP addresses and router/VLAN/firewall isolation.\n5. If the camera uses a factory static IP, consult its model manual before changing your adapter settings.', style: TextStyle(height: 1.45)),
                      const SizedBox(height: 8),
                      Text('No tested TCP service responded. A firewall or disabled service can cause this result; it does not prove the camera is powered off.', style: TextStyle(color: muted, fontSize: 11, height: 1.35)),
                      Align(alignment: Alignment.centerLeft, child: TextButton.icon(onPressed: () { Navigator.pop(sheetContext); unawaited(_reachability()); }, icon: const Icon(Icons.network_check, size: 16), label: const Text('Check reachability again'))),
                    ],
                  )),
                ),
                const SizedBox(height: 10),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  FilledButton.icon(onPressed: () {
                    Navigator.pop(sheetContext);
                    unawaited(_initializeCamera(d));
                  }, icon: const Icon(Icons.login), label: const Text('Login / initialize')),
                  if (canLiveView)
                    OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(sheetContext);
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (mounted) {
                            unawaited(_openLiveView(d));
                          }
                        });
                      },
                      icon: const Icon(Icons.play_circle_outline),
                      label: const Text('Live view'),
                    ),
                  OutlinedButton.icon(onPressed: () { Navigator.pop(sheetContext); unawaited(_refreshDevice(d)); },
                    icon: const Icon(Icons.refresh), label: const Text('Refresh info')),
                  OutlinedButton.icon(onPressed: () { Navigator.pop(sheetContext); unawaited(_rename(d)); },
                    icon: const Icon(Icons.edit), label: const Text('Rename')),
                ]),
              ]),
              ListView(padding: const EdgeInsets.all(16), children: [
                _heading('Device', 'Read-only enrichment and supported maintenance'),
                _tool(Icons.refresh, 'Refresh device information', 'Request ONVIF device information, capabilities and network profile.', () { Navigator.pop(sheetContext); unawaited(_refreshDevice(d)); }),
                _tool(Icons.verified_outlined, 'Validate firmware candidate', 'Manifest identity and SHA-256 only. This does not install or flash firmware.', () { Navigator.pop(sheetContext); unawaited(_validateFirmwareCandidate(d)); }),
                _tool(Icons.restore, 'Factory reset', 'Disabled pending exact-model/firmware validation to match desktop safety policy.', () {}, enabled: false),
                _tool(Icons.restart_alt, 'Reboot camera', canReboot ? 'Send an explicitly confirmed ONVIF reboot request.' : 'Refresh the camera first to verify its ONVIF service.', () { Navigator.pop(sheetContext); unawaited(_rebootCamera(d)); }, enabled: canReboot),
                const Divider(height: 24),
                _heading('Network', 'Camera-side IPv4 settings reported by ONVIF'),
                _detail('Current IP', d.ipv4Address),
                _detail('Subnet mask', d.ipv4SubnetMask),
                _detail('Gateway', d.ipv4Gateway),
                _detail('DNS', d.ipv4DnsServer),
                _detail('DHCP', d.ipv4ConfigurationKnown ? (d.ipv4DhcpEnabled ? 'Enabled' : 'Disabled') : 'Unknown'),
                _tool(Icons.preview_outlined, 'Preview static IPv4', canConfigure ? 'Validate a proposed address without changing the camera.' : 'Refresh the camera first; a verified interface token is required.', () { Navigator.pop(sheetContext); unawaited(_previewStaticIpv4(d)); }, enabled: canConfigure),
                _tool(Icons.settings_ethernet, 'Apply static IPv4', canConfigure ? 'Send a guarded ONVIF network change after validation and confirmation.' : 'Unavailable until a verified ONVIF interface profile is available.', () { Navigator.pop(sheetContext); unawaited(_staticIp(d)); }, enabled: canConfigure),
                const Divider(height: 24),
              ]),
              deviceHistory.isEmpty
                ? const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('No operations recorded for this device yet.', style: TextStyle(color: muted))))
                : ListView(padding: const EdgeInsets.all(16), children: deviceHistory.map((entry) => Card(
                    child: ListTile(
                      dense: true,
                      leading: Icon(entry.outcome.toLowerCase().contains('fail') ? Icons.error_outline : Icons.history,
                        color: entry.outcome.toLowerCase().contains('fail') ? const Color(0xFFE58B82) : red),
                      title: Text(entry.operation),
                      subtitle: Text('${entry.outcome} · ${entry.occurredAt.toLocal()}\n${entry.details}'),
                      isThreeLine: entry.details.isNotEmpty,
                    ),
                  )).toList()),
            ])),
          ]),
        ),
      ),
    );
  }

  Widget _detail(String label,String value)=>Padding(padding:const EdgeInsets.symmetric(vertical:5),child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
    SizedBox(width:120,child:Text(label,style:const TextStyle(color:muted,fontSize:12))),
    Expanded(child:SelectableText(value.isEmpty?'Not available':value,style:const TextStyle(fontSize:13))),
  ]));


  Widget _deviceCard(CameraDevice d) {
    final checked = selected.contains(_key(d));
    final classification = DeviceClassifier.classify(d);
    final label = d.userLabel.isEmpty ? d.ipAddress : d.userLabel;
    final state = d.isCandidate ? 'Unverified candidate' : _reachabilityLabel(d.reachabilityStatus);
    final stateColor = d.isCandidate ? const Color(0xFFE6B45D) : _reachabilityColor(d.reachabilityStatus);
    return Card(
      margin: const EdgeInsets.only(bottom: 9),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _details(d),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 11, 8, 11),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Checkbox(
                visualDensity: VisualDensity.compact,
                value: checked,
                onChanged: (v) => setState(() => v == true ? selected.add(_key(d)) : selected.remove(_key(d))),
              ),
              Container(
                width: 42, height: 42,
                decoration: BoxDecoration(
                  color: red.withValues(alpha: .12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(d.isCandidate ? Icons.device_unknown : Icons.videocam_outlined,
                  size: 22, color: d.isCandidate ? const Color(0xFFE6B45D) : red),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14, letterSpacing: -.15)),
                    const SizedBox(height: 3),
                    Text(d.ipAddress, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Color(0xFFF1F2F3), fontSize: 12, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text('${d.manufacturer} ${d.model}'.trim().isEmpty ? 'Model not identified' : '${d.manufacturer} ${d.model}'.trim(),
                      maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: muted, fontSize: 11)),
                    const SizedBox(height: 7),
                    Wrap(spacing: 6, runSpacing: 5, children: [
                      _statusPill(classification.label, classification.confidenceLabel == 'Verified'
                        ? const Color(0xFF74D9A2) : const Color(0xFFB9BEC5)),
                      _statusPill(state, stateColor),
                    ]),
                  ],
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: 'Rename device',
                onPressed: () => unawaited(_rename(d)),
                icon: const Icon(Icons.edit_outlined, size: 18),
              ),
              const Icon(Icons.chevron_right, color: muted, size: 20),
            ],
          ),
        ),
      ),
    );
  }

  bool _isNotReachable(String status) => ReachabilityPresentation.isNotReachable(status);

  String _reachabilityLabel(String status) => ReachabilityPresentation.label(status);

  Color _reachabilityColor(String status) {
    switch (ReachabilityPresentation.state(status)) {
      case ReachabilityVisualState.reachable:
        return const Color(0xFF74D9A2);
      case ReachabilityVisualState.notReachable:
        return const Color(0xFFFF858F);
      case ReachabilityVisualState.permissionRequired:
        return const Color(0xFFE6B45D);
      case ReachabilityVisualState.unknown:
        return const Color(0xFFBDBDBD);
    }
  }

  Widget _statusPill(String label, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .13),
      border: Border.all(color: color.withValues(alpha: .38)),
      borderRadius: BorderRadius.circular(7),
    ),
    child: Text(label, style: TextStyle(color: color, fontSize: 10, fontWeight: FontWeight.w800)),
  );

  Widget _heading(String title,String subtitle)=>Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text(title,style:const TextStyle(fontSize:22,fontWeight:FontWeight.w800)),const SizedBox(height:4),Text(subtitle,style:const TextStyle(color:muted,fontSize:13)),
  ]);

  Widget _overview() => ListView(padding: const EdgeInsets.all(16), children: [
    _heading('Network workspace', 'Local camera discovery and device management'),
    const SizedBox(height: 14),
    DropdownButtonFormField<String>(
      key: ValueKey(interfaceName), initialValue: interfaceName, isExpanded: true,
      decoration: const InputDecoration(labelText: 'Interface for subnet tools', prefixIcon: Icon(Icons.lan_outlined)),
      items: [const DropdownMenuItem<String>(value: '', child: Text('All active IPv4 interfaces')),
        ...interfaces.map((n) => DropdownMenuItem(value: n.name, child: Text(n.name)))],
      onChanged: (v) { setState(() => interfaceName = v); unawaited(_loadNativeInterfaceDetails(v)); },
    ),
    const SizedBox(height: 8),
    Card(child: ListTile(
      dense: true, leading: const Icon(Icons.router_outlined, color: red),
      title: Text(activeInterface?.name ?? 'All active IPv4 interfaces'),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(_interfaceAddressSummary(activeInterface)),
        const SizedBox(height: 4),
        Text(nativeInterfaceDetails == null ? 'Native link diagnostics loading…' :
          nativeInterfaceDetails!['available'] == true
            ? "Link: ${nativeInterfaceDetails!['isUp'] == true ? 'Up' : 'Down'} · MTU: ${nativeInterfaceDetails!['mtu'] ?? 'Not exposed by this OS'}"
            : 'Native link details unavailable on this platform build',
          style: const TextStyle(color: muted, fontSize: 11)),
        const SizedBox(height: 4),
        Text(_nativeRouteSummary(), style: const TextStyle(color: muted, fontSize: 11)),
      ]),
    )),
    const SizedBox(height: 12),
    Card(child: ListTile(
      leading: Icon(discovery.isScanning ? Icons.radar : Icons.wifi_tethering, color: discovery.isScanning ? red : const Color(0xFF74C69D)),
      title: Text(discovery.isScanning ? 'Discovery in progress' : 'Discovery status'),
      subtitle: Text(discovery.status),
      trailing: Text('${discovery.devices.length} devices', style: const TextStyle(color: muted, fontWeight: FontWeight.w700)),
    )),
    if (reachabilityProgress.isNotEmpty) Padding(padding: const EdgeInsets.all(8), child: Text(reachabilityProgress, style: const TextStyle(color: muted))),
    if (subnetProgress.isNotEmpty) Padding(padding: const EdgeInsets.all(8), child: Text(subnetProgress, style: const TextStyle(color: muted))),
    const SizedBox(height: 8),
    _heading('Quick actions', 'Common field workflows'),
    _tool(Icons.radar, 'Discover devices', 'ONVIF, Oxita Contract B and UPnP discovery on all active IPv4 interfaces.', () => unawaited(_discover())),
    _tool(Icons.lan, 'Scan subnet', 'Bounded TCP scan. Responding hosts remain unverified candidates.', () => unawaited(_subnet())),
    _tool(Icons.network_check, 'Check reachability', 'Check selected devices or the visible live results.', () => unawaited(_reachability())),
    _tool(Icons.add_link, 'Add device manually', 'Add a known camera IP address or hostname.', () => unawaited(_manual())),
    _tool(Icons.devices_outlined, 'Open live devices', 'Search, filter, select and inspect currently discovered devices.', () => setState(() => tab = 1)),
  ]);

  Widget _emptyDeviceState() {
    final scanning = discovery.isScanning || discovery.isSubnetScanning;
    final hasDevices = discovery.devices.isNotEmpty;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              scanning ? Icons.radar : hasDevices ? Icons.filter_alt_off : Icons.videocam_off_outlined,
              size: 38,
              color: muted,
            ),
            const SizedBox(height: 12),
            Text(
              scanning ? 'Searching the network…' : hasDevices ? 'No devices match these filters' : 'No devices detected yet',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 7),
            Text(
              scanning ? discovery.status : hasDevices
                  ? 'Clear the search or filters to show the devices in this scan.'
                  : 'Discover devices on Wi-Fi or Ethernet, or run a subnet scan for a known camera network.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: muted, fontSize: 12, height: 1.4),
            ),
            if (scanning) ...[
              const SizedBox(height: 16),
              const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)),
            ] else if (hasDevices) ...[
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: () => setState(() {
                  search.clear();
                  manufacturerFilter = 'All manufacturers';
                  statusFilter = 'All statuses';
                  deviceTypeFilter = 'All device types';
                }),
                icon: const Icon(Icons.filter_alt_off),
                label: const Text('Clear filters'),
              ),
            ] else ...[
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: () => unawaited(_discover()),
                icon: const Icon(Icons.radar),
                label: const Text('Discover devices'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _devices() => Column(children: [
    Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 7),
      child: Column(children: [
        Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Live network devices', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            Text('${visible.length} matching · ${discovery.devices.length} total',
              style: const TextStyle(color: muted, fontSize: 11)),
          ])),
          IconButton(tooltip: 'Export CSV', onPressed: () => unawaited(_export()),
            icon: const Icon(Icons.file_download_outlined)),
        ]),
        const SizedBox(height: 7),
        DropdownButtonFormField<String>(
          key: ValueKey(interfaceName), initialValue: interfaceName, isExpanded: true,
          decoration: const InputDecoration(isDense: true, labelText: 'Subnet / maintenance interface', prefixIcon: Icon(Icons.lan_outlined)),
          items: [const DropdownMenuItem<String>(value: '', child: Text('All active IPv4 interfaces')),
            ...interfaces.map((n) => DropdownMenuItem(value: n.name, child: Text(n.name)))],
          onChanged: (v) { setState(() => interfaceName = v); unawaited(_loadNativeInterfaceDetails(v)); },
        ),
        const SizedBox(height: 7),
        Row(children: [
          Expanded(child: FilledButton.icon(
            onPressed: () => unawaited(_discover()),
            icon: Icon(discovery.isScanning || discovery.isLiveSession || discovery.isSubnetScanning
                ? Icons.stop : Icons.radar, size: 17),
            label: Text(discovery.isScanning || discovery.isLiveSession || discovery.isSubnetScanning
                ? 'Stop scan' : 'Discover'),
          )),
          const SizedBox(width: 6),
          Expanded(child: OutlinedButton.icon(
            onPressed: () => unawaited(_subnet()),
            icon: const Icon(Icons.lan, size: 17), label: const Text('Subnet scan'),
          )),
          const SizedBox(width: 6),
          Expanded(child: OutlinedButton.icon(
            onPressed: () => unawaited(_reachability()),
            icon: const Icon(Icons.network_check, size: 17), label: const Text('Reachability'),
          )),
        ]),
        if (discovery.status.isNotEmpty)
          Align(alignment: Alignment.centerLeft, child: Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Text(discovery.status, maxLines: 2, overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: muted, fontSize: 10)),
          )),
        const SizedBox(height: 7),
        TextField(controller: search, onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(isDense: true, prefixIcon: Icon(Icons.search), hintText: 'Search IP, MAC, manufacturer, model, serial or label')),
        const SizedBox(height: 7),
        Row(children: [
          Expanded(child: DropdownButtonFormField<String>(
            key: ValueKey(deviceTypeFilter), initialValue: deviceTypeFilter, isExpanded: true,
            decoration: const InputDecoration(isDense: true, labelText: 'Device type'),
            items: const ['All device types','camera','nvr','router','switch','printer','computer','unknown']
              .map((v) => DropdownMenuItem(value: v, child: Text(v == 'All device types' ? v : '${v[0].toUpperCase()}${v.substring(1)}', overflow: TextOverflow.ellipsis))).toList(),
            onChanged: (v) => setState(() => deviceTypeFilter = v ?? 'All device types'),
          )),
          const SizedBox(width: 7),
          Expanded(child: DropdownButtonFormField<String>(
            key: ValueKey(statusFilter), initialValue: statusFilter, isExpanded: true,
            decoration: const InputDecoration(isDense: true, labelText: 'Status'),
            items: const ['All statuses','Online','Offline','Not reachable','Activated','Not activated','Unverified candidates']
              .map((v) => DropdownMenuItem(value: v, child: Text(v, overflow: TextOverflow.ellipsis))).toList(),
            onChanged: (v) => setState(() => statusFilter = v ?? 'All statuses'),
          )),
        ]),
        const SizedBox(height: 7),
        DropdownButtonFormField<String>(
          key: ValueKey(manufacturerFilter),
          initialValue: manufacturerFilter,
          isExpanded: true,
          decoration: const InputDecoration(isDense: true, labelText: 'Manufacturer / discovery source'),
          items: manufacturerOptions
              .map((value) => DropdownMenuItem(value: value, child: Text(value, overflow: TextOverflow.ellipsis)))
              .toList(),
          onChanged: (value) => setState(() => manufacturerFilter = value ?? 'All manufacturers'),
        ),
        const SizedBox(height: 4),
        Row(children: [
          TextButton(onPressed: () => setState(() => selected.addAll(visible.map(_key))), child: const Text('Select all')),
          TextButton(onPressed: () => setState(selected.clear), child: const Text('Clear')),
          const Spacer(),
          Text('${selected.length} selected', style: const TextStyle(color: muted, fontSize: 11)),
        ]),
      ]),
    ),
    Expanded(child: loading ? const Center(child: CircularProgressIndicator()) :
      visible.isEmpty ? _emptyDeviceState() :
      ListView.builder(padding: const EdgeInsets.fromLTRB(10, 0, 10, 12),
        itemCount: visible.length, itemBuilder: (context, index) => _deviceCard(visible[index]))),
  ]);

  Future<void> _showSafeSubnetRecovery() async {
    final network = activeInterface;
    if (network == null) {
      _msg('Select the Ethernet or Wi-Fi adapter connected to the camera network first.');
      return;
    }
    final ipv4Addresses = network.addresses.where((a) => a.type == InternetAddressType.IPv4).toList();
    if (ipv4Addresses.isEmpty) {
      _msg('The selected adapter has no reported IPv4 address.');
      return;
    }
    final ipv4 = ipv4Addresses.first;
    final nativeAddresses = _nativeIpv4Addresses().where((a) => a['address'] == ipv4.address).toList();
    final native = nativeAddresses.isEmpty ? null : nativeAddresses.first;
    final hostPrefix = native?['prefixLength'];
    if (hostPrefix is! num || hostPrefix < 1 || hostPrefix > 30) {
      _msg('The selected adapter prefix is unknown. Recovery planning is blocked rather than guessing.');
      return;
    }
    final cameraAddress = TextEditingController();
    final cameraPrefix = TextEditingController(text: '24');
    final values = await showDialog<List<String>>(context: context, builder: (context) => AlertDialog(
      title: const Text('Different-subnet recovery'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Text('Selected adapter: ${network.name} · ${ipv4.address}/${hostPrefix.toInt()}'),
        const SizedBox(height: 10),
        TextField(controller: cameraAddress, decoration: const InputDecoration(labelText: 'Camera IPv4 address')),
        TextField(controller: cameraPrefix, keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'Camera subnet prefix (1–30)')),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, [cameraAddress.text.trim(), cameraPrefix.text.trim()]),
          child: const Text('Build recovery plan')),
      ],
    ));
    cameraAddress.dispose();
    cameraPrefix.dispose();
    if (values == null || !mounted) return;
    final prefix = int.tryParse(values[1]);
    if (prefix == null) {
      _msg('Enter a valid camera subnet prefix.');
      return;
    }
    final gateway = nativeInterfaceDetails?['defaultGateway'] is String
        ? nativeInterfaceDetails!['defaultGateway'] as String : '';
    final dhcp = nativeInterfaceDetails?['dhcpState'] is String
        ? nativeInterfaceDetails!['dhcpState'] as String : 'unknown';
    final plan = SafeSubnetRecovery.buildPlan(
      cameraAddress: values[0],
      cameraPrefixLength: prefix,
      originalHost: HostNetworkSnapshot(
        address: ipv4.address,
        prefixLength: hostPrefix.toInt(),
        gateway: gateway,
        configurationMode: dhcp,
      ),
      reservedAddresses: gateway.isEmpty ? const {} : {gateway},
    );
    await _record('Different-subnet recovery plan', values[0],
      plan.state.name, plan.diagnostic);
    if (!mounted) return;
    await showDialog<void>(context: context, builder: (context) => AlertDialog(
      title: const Text('Recovery plan · manual only'),
      content: SizedBox(width: 520, child: SingleChildScrollView(child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(plan.diagnostic),
          const SizedBox(height: 10),
          if (plan.temporaryHostAddress.isNotEmpty)
            Text('Suggested temporary host address: ${plan.temporaryHostAddress}/${plan.temporaryHostPrefixLength}',
              style: const TextStyle(fontWeight: FontWeight.w700)),
          if (plan.manualSteps.isNotEmpty) ...[
            const SizedBox(height: 12), const Text('Manual steps', style: TextStyle(fontWeight: FontWeight.w700)),
            ...plan.manualSteps.map((step) => Padding(padding: const EdgeInsets.only(top: 5), child: Text('• $step'))),
          ],
          if (plan.restorationSteps.isNotEmpty) ...[
            const SizedBox(height: 12), const Text('Restoration steps', style: TextStyle(fontWeight: FontWeight.w700)),
            ...plan.restorationSteps.map((step) => Padding(padding: const EdgeInsets.only(top: 5), child: Text('• $step'))),
          ],
          const SizedBox(height: 12),
          const Text('Oxita does not change adapter settings automatically. A suggested address is not proven free; verify it independently before applying it. Restore the original adapter configuration after recovery.',
            style: TextStyle(color: muted, fontSize: 11)),
        ],
      ))),
      actions: [FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
    ));
  }

  Widget _tools()=>ListView(padding:const EdgeInsets.all(18),children:[
    _heading('Network tools','Installer and field-technician workflows'),
    _tool(Icons.radar,'ONVIF + Oxita + UPnP + TCP discovery','Runs protocol discovery and an automatic TCP sweep using verified native IPv4 subnet prefixes on selected or all active interfaces.',()=>unawaited(_discover())),
    _tool(Icons.lan,discovery.isSubnetScanning?'Cancel subnet scan':'Manual subnet scan','Scan a chosen IPv4 CIDR when native interface-prefix details are unavailable; TCP responders remain unverified candidates. $subnetProgress',()=>unawaited(_subnet())),
    _tool(Icons.network_check,checking?'Cancel reachability checks':'Check reachability','Checks selected devices or all visible devices when none selected.',()=>unawaited(_reachability())),
    _tool(Icons.swap_horiz,'Different-subnet recovery','Build a guided temporary-IP plan with original adapter settings and restoration steps. No automatic host-network changes.',()=>unawaited(_showSafeSubnetRecovery())),
    _tool(Icons.add_link,'Add device manually','Add a known camera IPv4 address.',()=>unawaited(_manual())),
    _tool(Icons.file_download,'Export live scan CSV','Share the current live scan results with device, network and capability fields.',()=>unawaited(_export())),
    _tool(Icons.playlist_add_check,'Batch refresh selected cameras',batchRunning ? batchProgress : 'Sequential ONVIF read-only refresh; unsupported targets are skipped.',()=>unawaited(_batchRefresh())),
    _tool(Icons.route,'Multi-camera IPv4 assignment','Plan, preflight and sequentially apply static addresses to selected cameras. Writes remain blocked unless every live conflict probe positively reports clear.',()=>unawaited(_previewIpAssignmentPlan()),enabled: !batchRunning),
    if (_focusedDevice != null) _tool(Icons.verified_outlined,'Validate firmware package candidate','Check manifest identity and SHA-256 for the selected camera. Does not flash.',()=>unawaited(_validateFirmwareCandidate(_focusedDevice!))),
    const SizedBox(height:14),_heading('Feature availability','Unimplemented desktop features stay unavailable'),
    _cap('ONVIF discovery and enrichment','Available when supported',true),
    _cap('TCP reachability and expanded subnet scan','Common camera, management, printer and computer ports; up to 4,096 hosts',true),
    _cap('Static IPv4 over ONVIF','Single-camera workflow · verified interface required',true),
    _cap('Batch read-only refresh','Sequential, per-device preflight and cancellation',true),
    _cap('Multi-camera IPv4 assignment','Sequential ONVIF writes with per-camera immediate preflight; Android/iOS currently fail closed when probe cannot prove clear',true),
    _cap('Firmware package candidate validation','Metadata + SHA-256 only · no signature verification or flashing',true),
    _cap('Bulk image settings','Not implemented',false),
    _cap('First-time vendor activation','Requires a verified model-specific activation workflow; opening the camera web page is not proof of activation',false),
    _cap('Reboot / DHCP / DNS','ONVIF operations with confirmation and read-back where supported',true),
    _cap('Firmware flashing','Not implemented · package candidate validation only',false),
    _cap('NVR channels','Not implemented',false),
    _cap('CP Plus / Hikvision / Prama adapters','No verified vendor adapters',false),
  ]);

  Widget _tool(IconData icon, String title, String subtitle, VoidCallback action, {bool enabled = true}) => Card(child: ListTile(leading: Icon(icon, color: enabled ? red : muted), title: Text(title), subtitle: Text(subtitle), trailing: Icon(Icons.chevron_right, color: enabled ? muted : Colors.white24), onTap: enabled ? action : null));
  Widget _cap(String title,String subtitle,bool ok)=>Card(child:ListTile(dense:true,title:Text(title),subtitle:Text(subtitle),trailing:Icon(ok?Icons.check_circle_outline:Icons.lock_outline,color:ok?const Color(0xFF74C69D):muted)));

  CameraDevice? get _focusedDevice {
    for (final device in discovery.devices) {
      if (_key(device) == focusedDeviceKey) return device;
    }
    return null;
  }

  Widget _operationEvidence(CameraDevice device) {
    final entries = OperationCompatibility.evaluate(
      discoverySources: device.discoverySources,
      capabilities: device.capabilities,
    );
    return Card(child: ExpansionTile(
      title: const Text('Operation compatibility evidence'),
      subtitle: const Text('Evidence is not vendor certification'),
      children: entries.map((entry) {
        final status = entry.status;
        final color = status == OperationEvidenceStatus.deviceResponded
            ? const Color(0xFF74C69D)
            : status == OperationEvidenceStatus.notImplemented ||
                    status == OperationEvidenceStatus.serviceAdvertisedNotVerified
                ? const Color(0xFFE6B45D) : muted;
        return ListTile(
          dense: true,
          title: Text(entry.operation, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          subtitle: Text('${entry.statusLabel} · ${entry.evidence}', style: const TextStyle(fontSize: 11, color: muted)),
          leading: Icon(status == OperationEvidenceStatus.deviceResponded
              ? Icons.check_circle_outline
              : status == OperationEvidenceStatus.notImplemented ? Icons.block_outlined : Icons.info_outline,
              color: color, size: 19),
        );
      }).toList(),
    ));
  }

  Widget _maintenance() {
    final device = _focusedDevice;
    if (device == null) {
      return ListView(padding: const EdgeInsets.all(18), children: [
        _heading('Maintenance', 'Camera actions and network configuration'),
        const SizedBox(height: 14),
        const Card(child: Padding(padding: EdgeInsets.all(20), child: Text(
          'Select a camera from the Devices page and open its details first. The selected camera will appear here for maintenance actions.',
          style: TextStyle(color: muted, height: 1.45),
        ))),
        _cap('Static IPv4 configuration', 'Requires a refreshed ONVIF interface profile', false),
        _cap('Firmware package validation', 'Candidate metadata and SHA-256 only; flashing unavailable', false),
      ]);
    }
    final canConfigure = device.ipv4ConfigurationKnown && device.networkInterfaceToken.isNotEmpty;
    // Factory reset remains unavailable until exact-model/firmware validation is recorded.
    final canReboot = device.discoverySources.any((source) => source.startsWith('ONVIF')) && device.deviceServiceUrl.isNotEmpty;
    return ListView(padding: const EdgeInsets.all(18), children: [
      _heading('Maintenance', 'Actions for the selected camera'),
      const SizedBox(height: 14),
      Card(child: ListTile(
        leading: const Icon(Icons.videocam, color: red),
        title: Text(device.userLabel.isEmpty ? device.ipAddress : device.userLabel),
        subtitle: Text('${device.ipAddress} · ${device.manufacturer} · ${device.model}'),
        trailing: Text(device.reachabilityStatus, style: const TextStyle(color: muted, fontSize: 11)),
      )),
      const SizedBox(height: 14),
      _heading('Device actions', 'Refresh camera information or open its web interface'),
      const SizedBox(height: 8),
      Row(children: [
        Expanded(child: OutlinedButton.icon(
          onPressed: () => unawaited(_refreshDevice(device)),
          icon: const Icon(Icons.refresh), label: const Text('Refresh info'),
        )),
        const SizedBox(width: 8),
        Expanded(child: OutlinedButton.icon(
          onPressed: () => unawaited(_initializeCamera(device)),
          icon: const Icon(Icons.open_in_browser), label: const Text('Initialize device'),
        )),
      ]),
      const SizedBox(height: 20),
      _heading('Camera maintenance', 'Only verified ONVIF operations are exposed'),
      const SizedBox(height: 8),
      OutlinedButton.icon(
        onPressed: null,
        icon: const Icon(Icons.restore, color: Color(0xFFC62836)),
        label: const Text('Factory reset unavailable — model validation required'),
      ),
      OutlinedButton.icon(
        onPressed: canReboot ? () => unawaited(_rebootCamera(device)) : null,
        icon: const Icon(Icons.restart_alt), label: const Text('Reboot camera'),
      ),
      const SizedBox(height: 20),
      _heading('IPv4 network configuration', 'Camera-side settings reported by ONVIF'),
      const SizedBox(height: 8),
      _detail('Current IP', device.ipv4Address),
      _detail('Subnet mask', device.ipv4SubnetMask),
      _detail('Gateway', device.ipv4Gateway),
      _detail('DNS', device.ipv4DnsServer),
      _detail('DHCP', device.ipv4ConfigurationKnown ? (device.ipv4DhcpEnabled ? 'Enabled' : 'Disabled') : 'Unknown'),
      _detail('Interface token', device.networkInterfaceToken),
      const SizedBox(height: 10),
      Row(children: [
        Expanded(child: OutlinedButton(
          onPressed: canConfigure ? () => unawaited(_previewStaticIpv4(device)) : null,
          child: const Text('Preview IP'),
        )),
        const SizedBox(width: 8),
        Expanded(child: FilledButton(
          onPressed: canConfigure ? () => unawaited(_staticIp(device)) : null,
          child: const Text('Apply static IPv4'),
        )),
      ]),
      const SizedBox(height: 8),
      Row(children: [
        Expanded(child: OutlinedButton(
          onPressed: canConfigure ? () => unawaited(_configureDhcp(device)) : null,
          child: Text(device.ipv4DhcpEnabled ? 'Disable DHCP' : 'Enable DHCP'),
        )),
        const SizedBox(width: 8),
        Expanded(child: OutlinedButton(
          onPressed: canConfigure ? () => unawaited(_configureDns(device)) : null,
          child: const Text('Configure DNS'),
        )),
      ]),
      const SizedBox(height: 20),
      _heading('Firmware status', 'Read-only information from the camera'),
      const SizedBox(height: 8),
      _detail('Reported firmware', device.firmwareVersion),
      OutlinedButton.icon(onPressed: () => unawaited(_validateFirmwareCandidate(device)), icon: const Icon(Icons.verified_outlined), label: const Text('Validate package candidate')),
      const Card(child: ListTile(
        leading: Icon(Icons.lock_outline, color: muted),
        title: Text('Firmware flashing unavailable'),
        subtitle: Text('The desktop main branch only validates package metadata and SHA-256 candidates. Vendor signature verification, authorized transport and recovery are not implemented.'),
      )),
      const SizedBox(height: 8),
      _cap('Factory reset', 'Disabled pending exact-model and firmware validation', false),
      _cap('Reboot', 'ONVIF SystemReboot request · explicit confirmation; acceptance is not completion', true),
      _cap('DHCP / DNS write configuration', 'ONVIF writes with read-back verification', true),
      const SizedBox(height: 14),
      _heading('Compatibility', 'Operation-level support and evidence'),
      _operationEvidence(device),
    ]);
  }


  Future<void> _exportDiagnostics() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Review diagnostic export'),
        content: const Text(
          'The support bundle includes OS/app details, local IPv4 interface addresses, recent operation history and redacted rotating logs. '
          'It excludes the persistent device database, camera credentials and ONVIF interface tokens. '
          'Local addresses, camera IPs and activity timestamps may still be sensitive. You will be able to inspect the bundle before sharing.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Continue')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      final content = await diagnostics.buildSupportBundle(history: historyEntries, deviceCount: discovery.devices.length);
      if (!mounted) {
        return;
      }
      final share = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Inspect diagnostic bundle'),
          content: SizedBox(
            width: 620,
            height: 420,
            child: SingleChildScrollView(child: SelectableText(content, style: const TextStyle(fontSize: 11))),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            FilledButton.icon(onPressed: () => Navigator.pop(context, true), icon: const Icon(Icons.share), label: const Text('Share bundle')),
          ],
        ),
      );
      if (share != true || !mounted) return;
      final directory = await getTemporaryDirectory();
      final file = File('${directory.path}/oxita-mobile-diagnostics.txt');
      await file.writeAsString(content, flush: true);
      await SharePlus.instance.share(ShareParams(files: [XFile(file.path)], text: 'Oxita Camera IP Search diagnostic bundle'));
      await _record('Diagnostic export', file.uri.pathSegments.last, 'Prepared',
          'User inspected the redacted support bundle before opening the share sheet.');
    } catch (error) {
      await diagnostics.log('error', 'Diagnostic export failed: $error');
      _msg('Diagnostic export failed: $error');
    }
  }

  Widget _savedInventoryPage() => RefreshIndicator(
    onRefresh: () async {
      try {
        final restored = await localDataStore.loadInventory();
        if (mounted) setState(() => savedInventory = restored);
      } catch (error) {
        if (mounted) _msg('Could not read saved inventory: $error');
      }
    },
    child: ListView(
      padding: const EdgeInsets.all(18),
      children: [
        _heading('Saved inventory', 'Local camera records retained between app launches'),
        _detail('Saved devices', '${savedInventory.length}'),
        const SizedBox(height: 10),
        const Text('Saved records are separate from the live scan. A saved camera is not assumed to be online or reachable until it is rediscovered.',
          style: TextStyle(color: muted, fontSize: 12, height: 1.4)),
        const SizedBox(height: 12),
        if (savedInventory.isEmpty)
          const Card(child: Padding(padding: EdgeInsets.all(22), child: Text('No saved devices yet. Discover cameras to build the local inventory.')))
        else
          ...savedInventory.map((device) => Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              leading: const Icon(Icons.videocam_outlined, color: red),
              title: Text(device.userLabel.isEmpty ? device.ipAddress : device.userLabel,
                style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text('${device.ipAddress} · ${device.manufacturer} · ${device.model}\n'
                'MAC: ${device.macAddress.isEmpty ? 'Not reported' : device.macAddress}\n'
                'Last observed: ${device.lastSeen?.toLocal() ?? 'Unknown'}\nStatus: Not checked in this session',
                style: const TextStyle(color: muted, fontSize: 11)),
              isThreeLine: true,
            ),
          )),
      ],
    ),
  );

  Widget _history() => RefreshIndicator(
    onRefresh: _refreshHistory,
    child: ListView(
      padding: const EdgeInsets.all(18),
      children: [
        _heading('Operation history', 'Local audit trail for discovery and device-management actions'),
        const SizedBox(height: 8),
        const Text(
          'The latest 1,000 events are retained on this device. Sensitive-looking values are redacted before persistence; diagnostic redaction is best-effort.',
          style: TextStyle(color: muted, fontSize: 12, height: 1.4),
        ),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: OutlinedButton.icon(onPressed: _refreshHistory, icon: const Icon(Icons.refresh), label: const Text('Refresh'))),
          const SizedBox(width: 8),
          Expanded(child: FilledButton.icon(onPressed: _exportDiagnostics, icon: const Icon(Icons.support_agent), label: const Text('Export diagnostics'))),
        ]),
        const SizedBox(height: 12),
        if (historyEntries.isEmpty)
          const Card(child: Padding(padding: EdgeInsets.all(22), child: Text('No operations recorded yet. Discovery, scans and device changes will appear here.')))
        else
          ...historyEntries.map((entry) => Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              leading: Icon(
                entry.outcome.toLowerCase().contains('fail') ? Icons.error_outline :
                entry.outcome.toLowerCase().contains('cancel') ? Icons.cancel_outlined :
                Icons.history,
                color: entry.outcome.toLowerCase().contains('fail') ? const Color(0xFFE58B82) : red,
              ),
              title: Text(entry.operation, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 5),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${entry.outcome} · ${entry.target.isEmpty ? 'Local operation' : entry.target}'),
                  if (entry.details.isNotEmpty) Text(entry.details, style: const TextStyle(color: muted, fontSize: 11)),
                  Text(entry.occurredAt.toLocal().toString(), style: const TextStyle(color: muted, fontSize: 10)),
                ]),
              ),
              isThreeLine: true,
            ),
          )),
      ],
    ),
  );

  Widget _settings() => ListView(
    padding: const EdgeInsets.all(18),
    children: [
      _heading('Application settings', 'Local inventory, operation history and platform information'),
      _detail('Platform', Platform.operatingSystem),
      _detail('Active interface', interfaceName ?? 'Not selected'),
      _detail('Live devices', '${discovery.devices.length}'),
      _detail('Saved inventory', '${savedInventory.length}'),
      _detail('Saved operation history', '${historyEntries.length}'),
      const SizedBox(height: 12),
      _tool(Icons.key_outlined, 'Manage saved camera credentials',
        'View and remove credentials stored separately in the OS secure vault.',
        () => unawaited(_manageSavedCredentials())),
      const SizedBox(height: 12),
      const Text('Saved inventory and operation history are stored locally in app-private storage. Live reachability and session-scoped interface tokens are not restored.',
        style: TextStyle(color: muted, fontSize: 12)),
      const SizedBox(height: 12),
      const Text('iOS multicast/broadcast requires Apple multicast entitlement and physical-device validation. Android local-network permissions are handled by the native bootstrap runner.',
        style: TextStyle(color: muted, fontSize: 12)),
    ],
  );

  Widget _more() => DefaultTabController(
    length: 3,
    child: Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 4),
          child: Align(
            alignment: Alignment.centerLeft,
            child: _heading('More', 'Saved inventory, operation history and app settings'),
          ),
        ),
        if (localStoreWarning != null)
          Material(
            color: Theme.of(context).colorScheme.errorContainer,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              child: Row(children: [
                const Icon(Icons.warning_amber_rounded, size: 18),
                const SizedBox(width: 8),
                Expanded(child: Text(localStoreWarning!, style: const TextStyle(fontSize: 11))),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: 'Dismiss storage warning',
                  onPressed: () => setState(() => localStoreWarning = null),
                  icon: const Icon(Icons.close, size: 16),
                ),
              ]),
            ),
          ),
        const TabBar(
          isScrollable: true,
          tabs: [Tab(text: 'Saved devices'), Tab(text: 'History'), Tab(text: 'Settings')],
        ),
        Expanded(
          child: TabBarView(
            children: [_savedInventoryPage(), _history(), _settings()],
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:Row(children:[
      Image.asset('assets/oxita-logo.png',width:96,height:40,fit:BoxFit.contain,
        errorBuilder:(context,error,stack)=>const Icon(Icons.camera_alt,color:red,size:28)),
      const SizedBox(width:8),
      const Expanded(child:Text('CAMERA DEVICE MANAGER',maxLines:1,overflow:TextOverflow.ellipsis,
        style:TextStyle(fontSize:9,color:muted,fontWeight:FontWeight.w800,letterSpacing:1))),
    ]),actions:[IconButton(onPressed:()=>unawaited(_help()),icon:const Icon(Icons.help_outline),tooltip:'Help'),IconButton(onPressed:()=>unawaited(_manual()),icon:const Icon(Icons.add_circle_outline),tooltip:'Add device'),IconButton(onPressed:()=>unawaited(_export()),icon:const Icon(Icons.file_download),tooltip:'Export CSV')]),
    body:SafeArea(child:IndexedStack(index:tab,children:[_overview(),_devices(),_tools(),_maintenance(),_more()])),
    floatingActionButton:tab<2?FloatingActionButton.extended(onPressed:()=>unawaited(_discover()),backgroundColor:red,foregroundColor:Colors.white,
      icon:Icon(discovery.isScanning?Icons.stop:Icons.radar),label:Text(discovery.isScanning || discovery.isLiveSession || discovery.isSubnetScanning ? 'Stop scan' : 'Discover devices')):null,
    bottomNavigationBar:NavigationBar(selectedIndex:tab,onDestinationSelected:(v)=>setState(()=>tab=v),destinations:const[
      NavigationDestination(icon:Icon(Icons.grid_view),label:'Overview'),
      NavigationDestination(icon:Icon(Icons.videocam_outlined),label:'Devices'),
      NavigationDestination(icon:Icon(Icons.tune),label:'Tools'),
      NavigationDestination(icon:Icon(Icons.build_outlined),label:'Maintenance'),
      NavigationDestination(icon:Icon(Icons.more_horiz),label:'More'),
    ]),
  );
}
