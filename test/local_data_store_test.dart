import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:camera_ip_search_mobile/models/camera_device.dart';
import 'package:camera_ip_search_mobile/models/operation_history_entry.dart';
import 'package:camera_ip_search_mobile/services/local_data_store.dart';

void main() {
  group('LocalDataStore', () {
    late Directory directory;
    late LocalDataStore store;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('oxita-local-store-');
      store = LocalDataStore(directoryProvider: () async => directory);
    });

    tearDown(() async {
      if (await directory.exists()) await directory.delete(recursive: true);
    });

    test('serializes concurrent inventory read-merge-write operations', () async {
      const first = CameraDevice(id: 'camera-a', ipAddress: '192.168.1.10', macAddress: '00:11:22:33:44:55');
      const second = CameraDevice(id: 'camera-b', ipAddress: '192.168.1.11', macAddress: '00:11:22:33:44:66');
      await Future.wait([store.mergeInventory([first]), store.mergeInventory([second])]);
      final restored = await store.loadInventory();
      expect(restored.map((device) => device.ipAddress).toSet(), {'192.168.1.10', '192.168.1.11'});
    });

    test('strips session interface tokens and reachability on reload', () async {
      const device = CameraDevice(id: 'camera-a', ipAddress: '192.168.1.10', networkInterfaceToken: 'temporary', reachabilityStatus: 'Reachable');
      await store.mergeInventory([device]);
      final restored = (await store.loadInventory()).single;
      expect(restored.networkInterfaceToken, isEmpty);
      expect(restored.isCandidate, isFalse);
      expect(restored.reachabilityStatus, 'Not checked');
    });

    test('does not merge weak inventory records from different interfaces at the same IP', () async {
      const ethernet = CameraDevice(
        id: '192.168.1.50',
        ipAddress: '192.168.1.50',
        interfaceName: 'eth0',
        discoverySources: ['ONVIF WS-Discovery'],
      );
      const wifi = CameraDevice(
        id: '192.168.1.50',
        ipAddress: '192.168.1.50',
        interfaceName: 'wlan0',
        discoverySources: ['ONVIF WS-Discovery'],
      );

      final merged = await store.mergeInventory([ethernet, wifi]);
      expect(merged, hasLength(2));
      expect(merged.map((device) => device.interfaceName).toSet(),
          {'eth0', 'wlan0'});
    });

    test('clears address-bound service and reachability data after an IP change', () async {
      const saved = CameraDevice(
        id: 'camera-a',
        ipAddress: '192.168.1.10',
        macAddress: '00:11:22:33:44:55',
        manufacturer: 'Acme',
        serialNumber: 'SERIAL-A',
        deviceServiceUrl: 'http://192.168.1.10/onvif/device_service',
        networkSummary: '192.168.1.10 / 255.255.255.0',
        ipv4Address: '192.168.1.10',
        ipv4SubnetMask: '255.255.255.0',
        ipv4Gateway: '192.168.1.1',
        ipv4ConfigurationKnown: true,
        openPorts: [80, 554],
        reachabilityStatus: 'Reachable',
        reachabilityCheckedAt: '2026-12-14T07:00:00Z',
        lastSuccessfulResponseAt: '2026-12-14T07:00:00Z',
      );
      const refreshed = CameraDevice(
        id: 'camera-a',
        ipAddress: '192.168.1.20',
        macAddress: '00:11:22:33:44:55',
        manufacturer: 'Acme',
        serialNumber: 'SERIAL-A',
        discoverySources: [
          'ONVIF WS-Discovery',
          'ONVIF GetNetworkInterfaces',
        ],
        reachabilityStatus: 'Not checked',
        ipv4ConfigurationKnown: false,
      );

      await store.mergeInventory([saved]);
      final merged = (await store.mergeInventory([refreshed])).single;

      expect(merged.ipAddress, '192.168.1.20');
      expect(merged.deviceServiceUrl, isEmpty);
      expect(merged.networkSummary, isEmpty);
      expect(merged.ipv4Address, isEmpty);
      expect(merged.ipv4ConfigurationKnown, isFalse);
      expect(merged.openPorts, isEmpty);
      expect(merged.reachabilityStatus, 'Not checked');
      expect(merged.reachabilityCheckedAt, isEmpty);
      expect(merged.lastSuccessfulResponseAt, isEmpty);
    });

    test('preserves unverified candidate classification in saved inventory', () async {
      const candidate = CameraDevice(
        id: '192.168.1.25',
        ipAddress: '192.168.1.25',
        isCandidate: true,
        manufacturer: 'Unknown',
        model: 'Unverified network device',
      );
      await store.mergeInventory([candidate]);
      final restored = (await store.loadInventory()).single;
      expect(restored.isCandidate, isTrue);
      expect(restored.reachabilityStatus, 'Not checked');
    });

    test('does not overwrite malformed inventory during a merge', () async {
      final file = File('${directory.path}/inventory.json');
      const corrupt = '{"schemaVersion":1,"devices":[{"id":';
      await file.writeAsString(corrupt);
      await expectLater(
        store.mergeInventory(const [CameraDevice(id: 'camera-a', ipAddress: '192.168.1.10')]),
        throwsFormatException,
      );
      expect(await file.readAsString(), corrupt);
    });

    test('merges concurrent history saves instead of dropping earlier entries', () async {
      final first = OperationHistoryEntry(id: 101, occurredAt: DateTime.utc(2026, 12, 12), operation: 'Discovery', target: '192.168.1.10', outcome: 'Completed', details: 'first');
      final second = OperationHistoryEntry(id: 102, occurredAt: DateTime.utc(2026, 12, 13), operation: 'Reachability', target: '192.168.1.11', outcome: 'Completed', details: 'second');
      await Future.wait([store.saveHistory([first]), store.saveHistory([second])]);
      final restored = await store.loadHistory();
      expect(restored.map((entry) => entry.id).toSet(), {101, 102});
      expect(restored.first.id, 102);
    });

    test('does not overwrite malformed history during a save', () async {
      final file = File('${directory.path}/history.json');
      const corrupt = '{"schemaVersion":1,"entries":[{"id":';
      await file.writeAsString(corrupt);
      final entry = OperationHistoryEntry(id: 103, occurredAt: DateTime.utc(2026, 12, 13), operation: 'Discovery', target: '192.168.1.10', outcome: 'Completed', details: 'new');
      await expectLater(store.saveHistory([entry]), throwsFormatException);
      expect(await file.readAsString(), corrupt);
    });

    test('merges the same camera when MAC formatting differs', () async {
      const first = CameraDevice(id: 'camera-a', ipAddress: '192.168.1.10', macAddress: '00:11:22:33:44:55', manufacturer: 'CP PLUS');
      const refreshed = CameraDevice(id: 'camera-b', ipAddress: '192.168.1.99', macAddress: '0011.2233.4455', manufacturer: 'CP PLUS');
      await store.mergeInventory([first]);
      final merged = await store.mergeInventory([refreshed]);
      expect(merged, hasLength(1));
      expect(merged.single.ipAddress, '192.168.1.99');
    });

    test('upgrades a weak saved IP identity when the camera is confirmed', () async {
      const candidate = CameraDevice(
        id: '192.168.1.10',
        ipAddress: '192.168.1.10',
        userLabel: 'Front gate',
        isCandidate: true,
      );
      const confirmed = CameraDevice(
        id: '00:11:22:33:44:55',
        ipAddress: '192.168.1.10',
        macAddress: '00:11:22:33:44:55',
        manufacturer: 'CP PLUS',
        model: 'Camera X',
        serialNumber: 'SERIAL-X',
      );
      await store.mergeInventory([candidate]);
      final merged = await store.mergeInventory([confirmed]);
      expect(merged, hasLength(1));
      expect(merged.single.macAddress, '00:11:22:33:44:55');
      expect(merged.single.userLabel, 'Front gate');
    });

    test('does not treat an unknown ONVIF manufacturer as a strong identity', () async {
      const weak = CameraDevice(
        id: '192.168.1.30',
        ipAddress: '192.168.1.30',
        manufacturer: 'ONVIF device (manufacturer unknown)',
        serialNumber: 'SERIAL-X',
      );
      const confirmed = CameraDevice(
        id: '00:11:22:33:44:77',
        ipAddress: '192.168.1.30',
        macAddress: '00:11:22:33:44:77',
        manufacturer: 'CP PLUS',
        serialNumber: 'SERIAL-X',
      );
      await store.mergeInventory([weak]);
      final merged = await store.mergeInventory([confirmed]);
      expect(merged, hasLength(1));
      expect(merged.single.macAddress, '00:11:22:33:44:77');
    });

    test('preserves previously known camera metadata when a scan is sparse', () async {
      const saved = CameraDevice(
        id: 'camera-a',
        ipAddress: '192.168.1.10',
        macAddress: '00:11:22:33:44:55',
        userLabel: 'Front gate',
        manufacturer: 'CP PLUS',
        model: 'Model X',
        firmwareVersion: '1.2.3',
        hardwareId: 'HW-X',
        serialNumber: 'SERIAL-X',
        capabilities: ['PTZ', 'Media'],
        openPorts: [80, 554],
        discoverySources: ['ONVIF GetDeviceInformation', 'ONVIF GetCapabilities'],
        ipv4Address: '192.168.1.10',
        ipv4SubnetMask: '255.255.255.0',
        ipv4Gateway: '192.168.1.1',
        ipv4DnsServer: '8.8.8.8',
        ipv4DhcpEnabled: false,
        ipv4ConfigurationKnown: true,
      );
      const sparse = CameraDevice(
        id: 'camera-a',
        ipAddress: '192.168.1.10',
        macAddress: '00:11:22:33:44:55',
        discoverySources: ['Project UDP 9988'],
      );
      await store.mergeInventory([saved]);
      final merged = (await store.mergeInventory([sparse])).single;
      expect(merged.userLabel, 'Front gate');
      expect(merged.manufacturer, 'CP PLUS');
      expect(merged.model, 'Model X');
      expect(merged.firmwareVersion, '1.2.3');
      expect(merged.hardwareId, 'HW-X');
      expect(merged.serialNumber, 'SERIAL-X');
      expect(merged.capabilities, containsAll(['PTZ', 'Media']));
      expect(merged.openPorts, containsAll([80, 554]));
      expect(merged.ipv4ConfigurationKnown, isTrue);
      expect(merged.ipv4DnsServer, '8.8.8.8');
    });

    test('clears stale network profile when fresh interface read-back is unknown', () async {
      const saved = CameraDevice(
        id: 'camera-a',
        ipAddress: '192.168.1.10',
        macAddress: '00:11:22:33:44:55',
        ipv4Address: '192.168.1.10',
        ipv4SubnetMask: '255.255.255.0',
        ipv4Gateway: '192.168.1.1',
        ipv4ConfigurationKnown: true,
      );
      const refreshed = CameraDevice(
        id: 'camera-a',
        ipAddress: '192.168.1.10',
        macAddress: '00:11:22:33:44:55',
        discoverySources: ['ONVIF GetNetworkInterfaces'],
        ipv4ConfigurationKnown: false,
      );
      await store.mergeInventory([saved]);
      final merged = (await store.mergeInventory([refreshed])).single;
      expect(merged.ipv4ConfigurationKnown, isFalse);
      expect(merged.ipv4Address, isEmpty);
      expect(merged.ipv4SubnetMask, isEmpty);
      expect(merged.ipv4Gateway, isEmpty);
      expect(merged.ipv4DnsServer, isEmpty);
    });

    test('does not merge different known serials by IP when vendor is unknown', () async {
      const first = CameraDevice(
        id: 'camera-a',
        ipAddress: '192.168.1.10',
        manufacturer: 'Unknown',
        serialNumber: 'SERIAL-A',
      );
      const second = CameraDevice(
        id: 'camera-b',
        ipAddress: '192.168.1.10',
        manufacturer: 'Unknown',
        serialNumber: 'SERIAL-B',
      );
      await store.mergeInventory([first]);
      final merged = await store.mergeInventory([second]);
      expect(merged, hasLength(2));
    });

    test('does not merge same MAC with conflicting serials when vendor is unknown', () async {
      const first = CameraDevice(
        id: 'camera-a',
        ipAddress: '192.168.1.10',
        macAddress: '00:11:22:33:44:55',
        manufacturer: 'Unknown',
        serialNumber: 'SERIAL-A',
      );
      const second = CameraDevice(
        id: 'camera-b',
        ipAddress: '192.168.1.10',
        macAddress: '00:11:22:33:44:55',
        manufacturer: 'Unknown',
        serialNumber: 'SERIAL-B',
      );
      await store.mergeInventory([first]);
      final merged = await store.mergeInventory([second]);
      expect(merged, hasLength(2));
    });

    test('does not merge a cloned MAC when known serials conflict', () async {
      const first = CameraDevice(
        id: 'camera-a',
        ipAddress: '192.168.1.10',
        macAddress: '00:11:22:33:44:55',
        manufacturer: 'CP PLUS',
        serialNumber: 'SERIAL-A',
      );
      const second = CameraDevice(
        id: 'camera-b',
        ipAddress: '192.168.1.10',
        macAddress: '00:11:22:33:44:55',
        manufacturer: 'CP PLUS',
        serialNumber: 'SERIAL-B',
      );
      await store.mergeInventory([first]);
      final merged = await store.mergeInventory([second]);
      expect(merged, hasLength(2));
    });

    test('does not merge two different strong camera identities by IP alone', () async {
      const first = CameraDevice(
        id: 'camera-a',
        ipAddress: '192.168.1.10',
        macAddress: '00:11:22:33:44:55',
      );
      const second = CameraDevice(
        id: 'camera-b',
        ipAddress: '192.168.1.10',
        macAddress: '00:11:22:33:44:66',
      );
      await store.mergeInventory([first]);
      final merged = await store.mergeInventory([second]);
      expect(merged, hasLength(2));
    });

    test('reads wait for pending writes to finish', () async {
      final entry = OperationHistoryEntry(id: 201, occurredAt: DateTime.utc(2026, 12, 13), operation: 'Discovery', target: '192.168.1.10', outcome: 'Completed', details: 'read-after-write');
      final write = store.saveHistory([entry]);
      final read = store.loadHistory();
      await write;
      expect((await read).single.id, 201);
    });
  });
}
