import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../models/camera_device.dart';
import '../models/operation_history_entry.dart';
import 'sensitive_data_redactor.dart';

/// Private, local-only persistence for saved device inventory and operation history.
/// Live discovery results remain owned by the discovery service and are never
/// restored as if they were currently reachable.
typedef LocalDataDirectoryProvider = Future<Directory> Function();

class LocalDataStore {
  LocalDataStore({this.directoryProvider});

  final LocalDataDirectoryProvider? directoryProvider;
  Future<void> _writeQueue = Future<void>.value();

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

  static const _schemaVersion = 1;
  static const _historyLimit = 250;

  Future<Directory> _directory() async {
    final provider = directoryProvider;
    final root = provider == null ? await getApplicationSupportDirectory() : await provider();
    final directory = provider == null
        ? Directory('${root.path}/oxita-camera-ip-search')
        : root;
    if (!await directory.exists()) await directory.create(recursive: true);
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
    // If the rename fails, retain the old inventory rather than deleting it first.
    await temporary.rename(file.path);
  }

  String _safeEndpoint(String value) {
    final uri = Uri.tryParse(value);
    return uri == null ? '' : uri.replace(userInfo: '').toString();
  }

  String _identity(CameraDevice device) {
    final mac = device.macAddress.replaceAll(RegExp(r'[^0-9a-fA-F]'), '').toLowerCase();
    if (RegExp(r'^[0-9a-f]{12}
    final serial = device.serialNumber.trim().toLowerCase();
    final vendor = device.manufacturer.trim().toLowerCase();
    if (serial.isNotEmpty && vendor.isNotEmpty) return 'serial:$vendor:$serial';
    return 'id:${device.id}';
  }

  Future<List<CameraDevice>> loadInventory() async {
    await _writeQueue;
    return _loadInventoryFromDisk();
  }

  Future<List<CameraDevice>> _loadInventoryFromDisk() async {
    final root = await _read('inventory.json');
    if (root == null) return [];
    if (root['schemaVersion'] != _schemaVersion) {
      throw const FormatException('Unsupported saved-inventory schema version. The original file was left unchanged.');
    }
    final raw = root['devices'];
    if (raw is! List) throw const FormatException('Saved inventory has an invalid devices collection.');
    return raw.whereType<Map>().map((entry) {
      try {
        final device = CameraDevice.fromJson(Map<String, dynamic>.from(entry));
        // Interface tokens are session-scoped and must never survive restart.
        return device.copyWith(
          networkInterfaceToken: '',
          onvifEndpoint: _safeEndpoint(device.onvifEndpoint),
          deviceServiceUrl: _safeEndpoint(device.deviceServiceUrl),
          isCandidate: false,
          reachabilityStatus: 'Not checked',
          reachabilityCheckedAt: '',
        );
      } catch (_) {
        return null;
      }
    }).whereType<CameraDevice>().toList(growable: false);
  }

  Future<List<CameraDevice>> mergeInventory(Iterable<CameraDevice> observed) {
    final snapshot = List<CameraDevice>.of(observed);
    return _serialize(() async {
      final merged = <String, CameraDevice>{
        for (final device in await _loadInventoryFromDisk()) _identity(device): device,
      };
      for (final device in snapshot) {
        if (device.ipAddress.trim().isEmpty) continue;
        merged[_identity(device)] = device.copyWith(
          networkInterfaceToken: '',
          onvifEndpoint: _safeEndpoint(device.onvifEndpoint),
          deviceServiceUrl: _safeEndpoint(device.deviceServiceUrl),
          isCandidate: false,
        );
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
      throw const FormatException('Unsupported operation-history schema version. The original file was left unchanged.');
    }
    final raw = root['entries'];
    if (raw is! List) throw const FormatException('Operation history has an invalid entries collection.');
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
          'operation': SensitiveDataRedactor.redact(entry.operation, maxLength: 2000),
          'target': SensitiveDataRedactor.redact(entry.target, maxLength: 2000),
          'outcome': SensitiveDataRedactor.redact(entry.outcome, maxLength: 2000),
          'details': SensitiveDataRedactor.redact(entry.details, maxLength: 2000),
        }).toList(),
      });
    });
  }}
).hasMatch(mac)) return 'mac:$mac';
    final serial = device.serialNumber.trim().toLowerCase();
    final vendor = device.manufacturer.trim().toLowerCase();
    if (serial.isNotEmpty && vendor.isNotEmpty) return 'serial:$vendor:$serial';
    return 'id:${device.id}';
  }

  Future<List<CameraDevice>> loadInventory() async {
    final root = await _read('inventory.json');
    if (root == null) return [];
    if (root['schemaVersion'] != _schemaVersion) {
      throw const FormatException('Unsupported saved-inventory schema version. The original file was left unchanged.');
    }
    final raw = root['devices'];
    if (raw is! List) throw const FormatException('Saved inventory has an invalid devices collection.');
    return raw.whereType<Map>().map((entry) {
      try {
        final device = CameraDevice.fromJson(Map<String, dynamic>.from(entry));
        // Interface tokens are session-scoped and must never survive restart.
        return device.copyWith(
          networkInterfaceToken: '',
          onvifEndpoint: _safeEndpoint(device.onvifEndpoint),
          deviceServiceUrl: _safeEndpoint(device.deviceServiceUrl),
          isCandidate: false,
          reachabilityStatus: 'Not checked',
          reachabilityCheckedAt: '',
        );
      } catch (_) {
        return null;
      }
    }).whereType<CameraDevice>().toList(growable: false);
  }

  Future<List<CameraDevice>> mergeInventory(Iterable<CameraDevice> observed) {
    final snapshot = List<CameraDevice>.of(observed);
    return _serialize(() async {
      final merged = <String, CameraDevice>{
        for (final device in await loadInventory()) _identity(device): device,
      };
      for (final device in snapshot) {
        if (device.ipAddress.trim().isEmpty) continue;
        merged[_identity(device)] = device.copyWith(
          networkInterfaceToken: '',
          onvifEndpoint: _safeEndpoint(device.onvifEndpoint),
          deviceServiceUrl: _safeEndpoint(device.deviceServiceUrl),
          isCandidate: false,
        );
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
    final root = await _read('history.json');
    if (root == null) return [];
    if (root['schemaVersion'] != _schemaVersion) {
      throw const FormatException('Unsupported operation-history schema version. The original file was left unchanged.');
    }
    final raw = root['entries'];
    if (raw is! List) throw const FormatException('Operation history has an invalid entries collection.');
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
        for (final entry in await loadHistory()) entry.id: entry,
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
          'operation': SensitiveDataRedactor.redact(entry.operation, maxLength: 2000),
          'target': SensitiveDataRedactor.redact(entry.target, maxLength: 2000),
          'outcome': SensitiveDataRedactor.redact(entry.outcome, maxLength: 2000),
          'details': SensitiveDataRedactor.redact(entry.details, maxLength: 2000),
        }).toList(),
      });
    });
  }}
