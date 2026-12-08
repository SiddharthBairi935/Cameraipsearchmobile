import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../models/camera_device.dart';
import '../models/operation_history_entry.dart';
import 'sensitive_data_redactor.dart';

class InventoryStore {
  InventoryStore({String? databasePath}) : _databasePathOverride = databasePath;
  final String? _databasePathOverride;

  static const _databaseName = 'oxita_camera_inventory.db';
  static const _databaseVersion = 2;
  static const maximumHistoryRecords = 1000;
  Database? _database;
  Future<void> _writeQueue = Future<void>.value();

  Future<Database> get _db async {
    if (_database != null && _database!.isOpen) return _database!;
    final path = _databasePathOverride ?? p.join((await getApplicationDocumentsDirectory()).path, _databaseName);
    _database = await openDatabase(
      path,
      version: _databaseVersion,
      onConfigure: (db) async {
        final result = await db.rawQuery('PRAGMA quick_check');
        final status = result.isEmpty ? '' : result.first.values.first.toString();
        if (status.toLowerCase() != 'ok') {
          throw StateError('Inventory database integrity check failed ($status). The original database was not modified. Preserve a copy before recovery.');
        }
        await db.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: (db, version) async {
        await db.execute('CREATE TABLE devices (device_key TEXT PRIMARY KEY, payload TEXT NOT NULL, updated_at TEXT NOT NULL)');
        await _createHistoryTable(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) await _createHistoryTable(db);
      },
    );
    return _database!;
  }

  static Future<void> _createHistoryTable(DatabaseExecutor db) async {
    await db.execute('CREATE TABLE IF NOT EXISTS operation_history (id INTEGER PRIMARY KEY AUTOINCREMENT, occurred_at TEXT NOT NULL, operation TEXT NOT NULL, target TEXT NOT NULL, outcome TEXT NOT NULL, details TEXT NOT NULL)');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_operation_history_id ON operation_history(id DESC)');
  }

  Future<String> get databasePath async => (await _db).path;

  Future<List<CameraDevice>> load() async {
    final rows = await (await _db).query('devices', orderBy: 'updated_at DESC');
    final result = <CameraDevice>[];
    for (final row in rows) {
      try {
        final json = jsonDecode(row['payload']! as String);
        if (json is Map<String, dynamic>) result.add(CameraDevice.fromJson(json));
      } on FormatException {
        // Isolate malformed JSON rows without losing the remaining inventory.
      } on TypeError {
        // Isolate rows with invalid field types.
      }
    }
    return result;
  }

  /// Reconciles inventory incrementally: unchanged payloads are not rewritten,
  /// changed devices are upserted, and only keys absent from the new snapshot
  /// are deleted. Writes are serialized so listener bursts cannot race.
  Future<void> save(List<CameraDevice> devices) {
    final next = _writeQueue.then((_) async {
      final db = await _db;
      final incoming = <String, String>{};
      for (final device in devices) {
        final key = device.macAddress.isNotEmpty ? device.macAddress : device.id;
        if (key.isEmpty) continue;
        incoming[key] = jsonEncode(device.toJson());
      }
      await db.transaction((txn) async {
        final existingRows = await txn.query('devices', columns: const ['device_key', 'payload']);
        final existing = <String, String>{
          for (final row in existingRows)
            row['device_key']! as String: row['payload']! as String,
        };
        final batch = txn.batch();
        for (final entry in incoming.entries) {
          if (existing[entry.key] == entry.value) continue;
          batch.insert('devices', {
            'device_key': entry.key,
            'payload': entry.value,
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        }
        for (final key in existing.keys) {
          if (!incoming.containsKey(key)) {
            batch.delete('devices', where: 'device_key = ?', whereArgs: [key]);
          }
        }
        await batch.commit(noResult: true);
      });
    });
    _writeQueue = next.catchError((Object _) {});
    return next;
  }

  Future<void> upsert(CameraDevice device) {
    final next = _writeQueue.then((_) async {
      final key = device.macAddress.isNotEmpty ? device.macAddress : device.id;
      if (key.isEmpty) return;
      final db = await _db;
      final payload = jsonEncode(device.toJson());
      final rows = await db.query('devices', columns: const ['payload'],
          where: 'device_key = ?', whereArgs: [key], limit: 1);
      if (rows.isNotEmpty && rows.first['payload'] == payload) return;
      await db.insert('devices', {
        'device_key': key,
        'payload': payload,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
    _writeQueue = next.catchError((Object _) {});
    return next;
  }

  Future<void> delete(CameraDevice device) async {
    final key = device.macAddress.isNotEmpty ? device.macAddress : device.id;
    await (await _db).delete('devices', where: 'device_key = ?', whereArgs: [key]);
  }

  Future<void> recordOperation({required String operation, String target = '', required String outcome, String details = ''}) async {
    final db = await _db;
    await db.insert('operation_history', {
      'occurred_at': DateTime.now().toUtc().toIso8601String(),
      'operation': SensitiveDataRedactor.redact(operation, maxLength: 2000),
      'target': SensitiveDataRedactor.redact(target, maxLength: 2000),
      'outcome': SensitiveDataRedactor.redact(outcome, maxLength: 2000),
      'details': SensitiveDataRedactor.redact(details, maxLength: 2000),
    });
    await db.rawDelete('DELETE FROM operation_history WHERE id NOT IN (SELECT id FROM operation_history ORDER BY id DESC LIMIT ?)', [maximumHistoryRecords]);
  }

  Future<List<OperationHistoryEntry>> loadHistory({int limit = 250}) async {
    final rows = await (await _db).query('operation_history', columns: const ['id', 'occurred_at', 'operation', 'target', 'outcome', 'details'], orderBy: 'id DESC', limit: limit.clamp(1, maximumHistoryRecords).toInt());
    return rows.map(OperationHistoryEntry.fromMap).toList(growable: false);
  }

  Future<int> deviceCount() async => Sqflite.firstIntValue(await (await _db).rawQuery('SELECT COUNT(*) FROM devices')) ?? 0;

  Future<String> integrityCheck() async {
    final rows = await (await _db).rawQuery('PRAGMA quick_check');
    return rows.isEmpty ? 'No integrity result returned' : rows.first.values.first.toString();
  }

  /// Creates a consistent, standalone SQLite backup after checkpointing WAL.
  Future<void> exportBackup(File destination) async {
    await _writeQueue;
    final db = await _db;
    await db.rawQuery('PRAGMA wal_checkpoint(FULL)');
    final source = File(db.path);
    await db.close();
    _database = null;
    try {
      await source.copy(destination.path);
    } finally {
      // Never leave the application database closed after a failed copy.
      await _db;
    }
  }

  /// Validates a mobile inventory backup, retains a pre-restore snapshot, and
  /// rolls back to that snapshot if the restored database fails integrity checks.
  Future<File> restoreBackup(File backup) async {
    await _writeQueue;
    final validationDb = await openDatabase(
      backup.path,
      readOnly: true,
      singleInstance: false,
    );
    try {
      final integrity = await validationDb.rawQuery('PRAGMA quick_check');
      final status = integrity.isEmpty ? '' : integrity.first.values.first.toString();
      if (status.toLowerCase() != 'ok') {
        throw StateError('Backup integrity check failed: $status');
      }
      final tables = await validationDb.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table' AND name IN ('devices','operation_history')",
      );
      final names = tables.map((row) => row['name']).toSet();
      if (!names.contains('devices') || !names.contains('operation_history')) {
        throw StateError('This file is not a compatible Oxita mobile inventory backup.');
      }
      final expectedColumns = <String, Set<String>>{
        'devices': {'device_key', 'payload', 'updated_at'},
        'operation_history': {'id', 'occurred_at', 'operation', 'target', 'outcome', 'details'},
      };
      for (final entry in expectedColumns.entries) {
        final columns = await validationDb.rawQuery('PRAGMA table_info(${entry.key})');
        final actual = columns.map((row) => row['name'] as String).toSet();
        if (!actual.containsAll(entry.value)) {
          throw StateError('Backup table ${entry.key} is missing required columns.');
        }
      }
      final versionRows = await validationDb.rawQuery('PRAGMA user_version');
      final version = versionRows.isEmpty ? 0 : (versionRows.first.values.first as num).toInt();
      if (version < 1 || version > _databaseVersion) {
        throw StateError('Backup schema version $version is not supported by this app.');
      }
      // Validate row payloads before replacing the live database.
      final deviceRows = await validationDb.query('devices', columns: const ['device_key', 'payload']);
      for (final row in deviceRows) {
        final payload = jsonDecode(row['payload']! as String);
        if (payload is! Map<String, dynamic> ||
            (payload['id'] is! String) ||
            (payload['ipAddress'] is! String)) {
          throw StateError('Backup contains an invalid device record.');
        }
      }
    } finally {
      await validationDb.close();
    }

    final live = await _db;
    await live.rawQuery('PRAGMA wal_checkpoint(FULL)');
    final livePath = live.path;
    await live.close();
    _database = null;
    final liveFile = File(livePath);
    final recovery = File('$livePath.pre-restore-${DateTime.now().toUtc().microsecondsSinceEpoch}');
    await liveFile.copy(recovery.path);
    try {
      await backup.copy(livePath);
      final restored = await _db;
      final check = await restored.rawQuery('PRAGMA quick_check');
      final result = check.isEmpty ? '' : check.first.values.first.toString();
      if (result.toLowerCase() != 'ok') {
        throw StateError('Restored database failed integrity validation: $result');
      }
      await restored.query('devices', limit: 1);
      await restored.query('operation_history', limit: 1);
      return recovery;
    } catch (_) {
      await _database?.close();
      _database = null;
      await recovery.copy(livePath);
      await _db;
      rethrow;
    }
  }

  Future<void> close() async {
    await _writeQueue;
    await _database?.close();
    _database = null;
  }
}