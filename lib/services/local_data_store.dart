import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../models/camera_device.dart';
import '../models/operation_history_entry.dart';
import 'device_identity_matcher.dart';
import 'sensitive_data_redactor.dart';

/// Private, local-only persistence for saved device inventory and operation history.
/// Live discovery results remain owned by the discovery service and are never
/// restored as if they were currently reachable.
typedef LocalDataDirectoryProvider = Future<Directory> Function();

class LocalDataStore {
  LocalDataStore({this.directoryProvider});

  final LocalDataDirectoryProvider? directoryProvider;
  Future<void> _writeQueue = Future<void>.value();

  static const _schemaVersion = 1;
  static const _historyLimit = 250;

  Future<T> _serialize<T>(Future<T> Function() operation) {
    final completer = Completer<T>();
    _writeQueue = _writeQueue.then((_) async {
      try {
        completer.complete(await operation());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  Future<Directory> _directory() async {
    final provider = directoryProvider;
    final root = provider == null
        ? await getApplicationSupportDirectory()
        : await provider();
    final directory = provider == null
        ? Directory('${root.path}/oxita-camera-ip-search')
        : root;
    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
    return directory;
  }

  Future<File> _file(String name) async =>
      File('${(await _directory()).path}/$name');

  Future<Map<String, dynamic>?> _read(String name) async {
    final file = await _file(name);
    if (!await file.exists()) return null;
    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! Map<String, dynamic>) {
      throw FormatException('The $name store must contain a JSON object.');
    }
    return decoded;
  }

  Future<void> _write(String name, Map<String, dynamic> value) async {
    final file = await _file(name);
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(jsonEncode(value), flush: true);
    // On mobile POSIX filesystems rename replaces the previous file atomically.
    // If the rename fails, retain the old file rather than deleting it first.
    await temporary.rename(file.path);
  }

  String _safeEndpoint(String value) {
    final uri = Uri.tryParse(value);
    return uri == null ? '' : uri.replace(userInfo: '').toString();
  }

  String _normalizedMac(String value) =>
      DeviceIdentityMatcher.normalizeMac(value).toLowerCase();

  String _serialIdentity(CameraDevice device) {
    final serial = device.serialNumber.trim().toLowerCase();
    final vendor = device.manufacturer.trim().toLowerCase();
    if (!_knownValue(serial) || !_knownValue(vendor)) {
      return '';
    }
    return 'serial:$vendor:$serial';
  }

  String _identity(CameraDevice device) {
    final mac = _normalizedMac(device.macAddress);
    final serialIdentity = _serialIdentity(device);
    if (mac.isNotEmpty) {
      final serialValue = device.serialNumber.trim().toLowerCase();
      if (serialIdentity.isNotEmpty) return 'mac:$mac|$serialIdentity';
      if (_knownValue(serialValue)) {
        return 'mac:$mac|serial:$serialValue';
      }
      return 'mac:$mac';
    }
    if (serialIdentity.isNotEmpty) {
      return serialIdentity;
    }
    final ip = device.ipAddress.trim();
    if (ip.isNotEmpty) {
      return 'ip:${device.interfaceName.trim()}|$ip';
    }
    final fallbackId = device.id.trim();
    return 'id:$fallbackId';
  }

  bool _hasStableIdentity(CameraDevice device) =>
      _normalizedMac(device.macAddress).isNotEmpty ||
      _serialIdentity(device).isNotEmpty;

  bool _canMerge(CameraDevice existing, CameraDevice incoming) {
    if (DeviceIdentityMatcher.hasConflictingSerialIdentity(existing, incoming)) {
      return false;
    }
    final existingMac = _normalizedMac(existing.macAddress);
    final incomingMac = _normalizedMac(incoming.macAddress);
    final existingSerial = _serialIdentity(existing);
    final incomingSerial = _serialIdentity(incoming);
    final existingSerialValue = existing.serialNumber.trim().toLowerCase();
    final incomingSerialValue = incoming.serialNumber.trim().toLowerCase();
    if (_knownValue(existingSerialValue) && _knownValue(incomingSerialValue) &&
        existingSerialValue != incomingSerialValue) {
      return false;
    }
    if (existingMac.isNotEmpty && incomingMac.isNotEmpty) {
      return existingMac == incomingMac &&
          !DeviceIdentityMatcher.hasConflictingSerialIdentity(existing, incoming);
    }
    if (existingSerial.isNotEmpty && incomingSerial.isNotEmpty) {
      return existingSerial == incomingSerial;
    }
    final existingEndpoint = existing.onvifEndpoint.trim().toLowerCase();
    final incomingEndpoint = incoming.onvifEndpoint.trim().toLowerCase();
    if (existingEndpoint.isNotEmpty && incomingEndpoint.isNotEmpty &&
        existingEndpoint == incomingEndpoint) {
      return !DeviceIdentityMatcher.hasConflictingSerialIdentity(existing, incoming);
    }
    if (existing.ipAddress.trim().isEmpty ||
        existing.ipAddress.trim() != incoming.ipAddress.trim()) {
      return false;
    }
    final existingInterface = existing.interfaceName.trim();
    final incomingInterface = incoming.interfaceName.trim();
    if (existingInterface != incomingInterface) {
      return false;
    }
    return !_hasStableIdentity(existing) || !_hasStableIdentity(incoming);
  }

  bool _knownValue(String value) {
    final normalized = value.trim().toLowerCase();
    return normalized.isNotEmpty &&
        normalized != 'n/a' &&
        !normalized.contains('unknown') &&
        !normalized.contains('unverified');
  }

  CameraDevice _mergeSavedDevice(CameraDevice? previous, CameraDevice incoming) {
    if (previous == null) {
      return incoming.copyWith(
        networkInterfaceToken: '',
        onvifEndpoint: _safeEndpoint(incoming.onvifEndpoint),
        deviceServiceUrl: _safeEndpoint(incoming.deviceServiceUrl),
      );
    }

    final networkUpdated =
        incoming.discoverySources.contains('ONVIF GetNetworkInterfaces');
    final dnsUpdated = incoming.discoverySources.contains('ONVIF GetDNS');
    final addressChanged =
        !incoming.isCandidate && previous.ipAddress != incoming.ipAddress;
    final clearAddressBoundProfile = addressChanged;
    final knownManufacturer = _knownValue(incoming.manufacturer);
    final knownModel = _knownValue(incoming.model);
    final knownHardware = _knownValue(incoming.hardwareId);
    final knownSerial = _serialIdentity(incoming).isNotEmpty;
    final incomingMac = _normalizedMac(incoming.macAddress).isNotEmpty;

    return incoming.copyWith(
      id: incoming.id.isNotEmpty ? incoming.id : previous.id,
      userLabel: incoming.userLabel.isNotEmpty
          ? incoming.userLabel
          : previous.userLabel,
      ipAddress: incoming.isCandidate ? previous.ipAddress : incoming.ipAddress,
      macAddress: incomingMac ? incoming.macAddress : previous.macAddress,
      manufacturer: knownManufacturer ? incoming.manufacturer : previous.manufacturer,
      model: knownModel ? incoming.model : previous.model,
      firmwareVersion: incoming.firmwareVersion.isNotEmpty
          ? incoming.firmwareVersion
          : previous.firmwareVersion,
      hardwareId: knownHardware ? incoming.hardwareId : previous.hardwareId,
      serialNumber: knownSerial ? incoming.serialNumber : previous.serialNumber,
      activationState: _knownValue(incoming.activationState)
          ? incoming.activationState
          : previous.activationState,
      discoverySources: {...previous.discoverySources, ...incoming.discoverySources}.toList(),
      capabilities: incoming.discoverySources.contains('ONVIF GetCapabilities')
          ? incoming.capabilities
          : {...previous.capabilities, ...incoming.capabilities}.toList(),
      interfaceName: networkUpdated || clearAddressBoundProfile
          ? incoming.interfaceName
          : incoming.interfaceName.isNotEmpty
              ? incoming.interfaceName
              : previous.interfaceName,
      onvifEndpoint: _safeEndpoint(incoming.onvifEndpoint.isNotEmpty
          ? incoming.onvifEndpoint
          : previous.onvifEndpoint),
      deviceServiceUrl: _safeEndpoint(addressChanged
          ? incoming.deviceServiceUrl
          : (incoming.deviceServiceUrl.isNotEmpty
              ? incoming.deviceServiceUrl
              : previous.deviceServiceUrl)),
      networkSummary: networkUpdated || clearAddressBoundProfile
          ? incoming.networkSummary
          : incoming.networkSummary.isNotEmpty
              ? incoming.networkSummary
              : previous.networkSummary,
      ipv4Address: networkUpdated || clearAddressBoundProfile
          ? incoming.ipv4Address
          : incoming.ipv4Address.isNotEmpty
              ? incoming.ipv4Address
              : previous.ipv4Address,
      ipv4SubnetMask: networkUpdated || clearAddressBoundProfile
          ? incoming.ipv4SubnetMask
          : incoming.ipv4SubnetMask.isNotEmpty
              ? incoming.ipv4SubnetMask
              : previous.ipv4SubnetMask,
      ipv4Gateway: networkUpdated || clearAddressBoundProfile
          ? incoming.ipv4Gateway
          : incoming.ipv4Gateway.isNotEmpty
              ? incoming.ipv4Gateway
              : previous.ipv4Gateway,
      ipv4DnsServer: dnsUpdated || networkUpdated || clearAddressBoundProfile
          ? incoming.ipv4DnsServer
          : incoming.ipv4DnsServer.isNotEmpty
              ? incoming.ipv4DnsServer
              : previous.ipv4DnsServer,
      ipv4DhcpEnabled: networkUpdated || clearAddressBoundProfile
          ? incoming.ipv4DhcpEnabled
          : incoming.ipv4ConfigurationKnown
              ? incoming.ipv4DhcpEnabled
              : previous.ipv4DhcpEnabled,
      ipv4ConfigurationKnown: networkUpdated || clearAddressBoundProfile
          ? incoming.ipv4ConfigurationKnown
          : incoming.ipv4ConfigurationKnown || previous.ipv4ConfigurationKnown,
      openPorts: (addressChanged
          ? incoming.openPorts.toList()
          : {...previous.openPorts, ...incoming.openPorts}.toList())..sort(),
      lastSeen: incoming.lastSeen ?? previous.lastSeen,
      reachabilityStatus: addressChanged
          ? incoming.reachabilityStatus
          : (incoming.reachabilityStatus != 'Not checked'
              ? incoming.reachabilityStatus
              : previous.reachabilityStatus),
      reachabilityCheckedAt: addressChanged
          ? incoming.reachabilityCheckedAt
          : (incoming.reachabilityCheckedAt.isNotEmpty
              ? incoming.reachabilityCheckedAt
              : previous.reachabilityCheckedAt),
      lastSuccessfulResponseAt: addressChanged
          ? incoming.lastSuccessfulResponseAt
          : (incoming.lastSuccessfulResponseAt.isNotEmpty
              ? incoming.lastSuccessfulResponseAt
              : previous.lastSuccessfulResponseAt),
      isCandidate: incoming.isCandidate && previous.isCandidate,
      networkInterfaceToken: '',
    );
  }

  Future<List<CameraDevice>> loadInventory() async {
    await _writeQueue;
    return _loadInventoryFromDisk();
  }

  Future<List<CameraDevice>> _loadInventoryFromDisk() async {
    final root = await _read('inventory.json');
    if (root == null) return [];
    if (root['schemaVersion'] != _schemaVersion) {
      throw const FormatException(
        'Unsupported saved-inventory schema version. The original file was left unchanged.',
      );
    }
    final raw = root['devices'];
    if (raw is! List) {
      throw const FormatException(
        'Saved inventory has an invalid devices collection.',
      );
    }
    return raw.whereType<Map>().map((entry) {
      try {
        final device = CameraDevice.fromJson(Map<String, dynamic>.from(entry));
        // Interface tokens and live reachability are session-scoped.
        return device.copyWith(
          networkInterfaceToken: '',
          onvifEndpoint: _safeEndpoint(device.onvifEndpoint),
          deviceServiceUrl: _safeEndpoint(device.deviceServiceUrl),
          reachabilityStatus: 'Not checked',
          reachabilityCheckedAt: '',
        );
      } catch (_) {
        return null;
      }
    }).whereType<CameraDevice>().toList(growable: false);
  }

  Future<List<CameraDevice>> mergeInventory(
    Iterable<CameraDevice> observed,
  ) {
    final snapshot = List<CameraDevice>.of(observed);
    return _serialize(() async {
      final merged = <String, CameraDevice>{};
      void insertWithoutOverwriting(CameraDevice device) {
        final baseKey = _identity(device);
        var key = baseKey;
        var suffix = 2;
        while (merged.containsKey(key)) {
          key = '$baseKey#$suffix';
          suffix++;
        }
        merged[key] = device;
      }

      for (final device in await _loadInventoryFromDisk()) {
        insertWithoutOverwriting(device);
      }
      for (final device in snapshot) {
        if (device.ipAddress.trim().isEmpty) continue;
        String? matchedKey;
        for (final entry in merged.entries) {
          if (_canMerge(entry.value, device)) {
            matchedKey = entry.key;
            break;
          }
        }
        final previous = matchedKey == null ? null : merged.remove(matchedKey);
        final mergedDevice = _mergeSavedDevice(previous, device);
        insertWithoutOverwriting(mergedDevice);
      }
      final devices = merged.values.toList(growable: false);
      await _write('inventory.json', {
        'schemaVersion': _schemaVersion,
        'updatedAt': DateTime.now().toUtc().toIso8601String(),
        'devices': devices.map((device) => device.toJson()).toList(),
      });
      return devices;
    });
  }

  Future<List<OperationHistoryEntry>> loadHistory() async {
    await _writeQueue;
    return _loadHistoryFromDisk();
  }

  Future<List<OperationHistoryEntry>> _loadHistoryFromDisk() async {
    final root = await _read('history.json');
    if (root == null) return [];
    if (root['schemaVersion'] != _schemaVersion) {
      throw const FormatException(
        'Unsupported operation-history schema version. The original file was left unchanged.',
      );
    }
    final raw = root['entries'];
    if (raw is! List) {
      throw const FormatException(
        'Operation history has an invalid entries collection.',
      );
    }
    return raw.whereType<Map>().map((entry) {
      try {
        return OperationHistoryEntry.fromMap(Map<String, Object?>.from(entry));
      } catch (_) {
        return null;
      }
    }).whereType<OperationHistoryEntry>().take(_historyLimit).toList();
  }

  Future<void> saveHistory(List<OperationHistoryEntry> entries) {
    final snapshot = List<OperationHistoryEntry>.of(entries);
    return _serialize(() async {
      // Merge with the on-disk history so a write racing startup restoration
      // cannot replace older records with a partial in-memory snapshot.
      final mergedById = <int, OperationHistoryEntry>{
        for (final entry in await _loadHistoryFromDisk()) entry.id: entry,
      };
      for (final entry in snapshot) {
        mergedById[entry.id] = entry;
      }
      final merged = mergedById.values.toList()
        ..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
      await _write('history.json', {
        'schemaVersion': _schemaVersion,
        'updatedAt': DateTime.now().toUtc().toIso8601String(),
        'entries': merged.take(_historyLimit).map((entry) => {
          'id': entry.id,
          'occurred_at': entry.occurredAt.toUtc().toIso8601String(),
          'operation': SensitiveDataRedactor.redact(
            entry.operation,
            maxLength: 2000,
          ),
          'target': SensitiveDataRedactor.redact(
            entry.target,
            maxLength: 2000,
          ),
          'outcome': SensitiveDataRedactor.redact(
            entry.outcome,
            maxLength: 2000,
          ),
          'details': SensitiveDataRedactor.redact(
            entry.details,
            maxLength: 2000,
          ),
        }).toList(),
      });
    });
  }
}
