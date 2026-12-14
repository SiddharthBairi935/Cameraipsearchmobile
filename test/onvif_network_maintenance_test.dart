import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:camera_ip_search_mobile/models/camera_device.dart';
import 'package:camera_ip_search_mobile/services/onvif_device_service.dart';
import 'package:camera_ip_search_mobile/services/operation_compatibility.dart';

CameraDevice device(int port, {bool dhcp = false}) => CameraDevice(
  id: '127.0.0.1', ipAddress: '127.0.0.1',
  deviceServiceUrl: 'http://127.0.0.1:$port/onvif/device_service',
  discoverySources: const ['ONVIF WS-Discovery'],
  manufacturer: 'Test Vendor', serialNumber: 'test-serial', hardwareId: 'test-hardware',
  networkInterfaceToken: 'if0', ipv4ConfigurationKnown: true,
  ipv4Address: '127.0.0.1', ipv4SubnetMask: '255.0.0.0',
  ipv4DhcpEnabled: dhcp,
);

void main() {
  test('blocks sensitive writes when the only MAC is an invalid placeholder', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var requests = 0;
    final subscription = server.listen((request) async {
      requests++;
      await utf8.decoder.bind(request).join();
      request.response.statusCode = 500;
      await request.response.close();
    });
    try {
      final untrusted = CameraDevice(
        id: '127.0.0.1',
        ipAddress: '127.0.0.1',
        deviceServiceUrl: 'http://127.0.0.1:${server.port}/onvif/device_service',
        discoverySources: const ['ONVIF WS-Discovery'],
        macAddress: '00:00:00:00:00:00',
        networkInterfaceToken: 'if0',
        ipv4ConfigurationKnown: true,
      );
      await expectLater(
        OnvifDeviceService().setDhcp(untrusted, enabled: true),
        throwsA(isA<OnvifException>()),
      );
      expect(requests, 0);
    } finally {
      await subscription.cancel();
      await server.close(force: true);
    }
  });

  test('does not trust a placeholder ONVIF manufacturer for serial identity', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var requests = 0;
    final subscription = server.listen((request) async {
      requests++;
      await utf8.decoder.bind(request).join();
      request.response.statusCode = 500;
      await request.response.close();
    });
    try {
      final untrusted = CameraDevice(
        id: '127.0.0.1',
        ipAddress: '127.0.0.1',
        deviceServiceUrl: 'http://127.0.0.1:${server.port}/onvif/device_service',
        discoverySources: const ['ONVIF WS-Discovery'],
        manufacturer: 'ONVIF device (manufacturer unknown)',
        serialNumber: 'SERIAL-1',
        networkInterfaceToken: 'if0',
        ipv4ConfigurationKnown: true,
      );
      await expectLater(
        OnvifDeviceService().setDhcp(untrusted, enabled: true),
        throwsA(isA<OnvifException>()),
      );
      expect(requests, 0);
    } finally {
      await subscription.cancel();
      await server.close(force: true);
    }
  });

  test('DHCP change is accepted only after interface read-back confirms it', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final subscription = server.listen((request) async {
      final body = await utf8.decoder.bind(request).join();
      request.response.headers.contentType = ContentType('application', 'soap+xml', charset: 'utf-8');
      if (body.contains('GetDeviceInformation')) {
        request.response.write('<s:Envelope xmlns:s="http://www.w3.org/2003/05/soap-envelope" xmlns:tds="http://www.onvif.org/ver10/device/wsdl"><s:Body><tds:GetDeviceInformationResponse><tds:Manufacturer>Test Vendor</tds:Manufacturer><tds:SerialNumber>test-serial</tds:SerialNumber><tds:HardwareId>test-hardware</tds:HardwareId></tds:GetDeviceInformationResponse></s:Body></s:Envelope>');
      } else if (body.contains('SetNetworkInterfaces')) {
        expect(body, contains('<tt:DHCP>true</tt:DHCP>'));
        expect(body, isNot(contains('<tt:Config>')));
        expect(body, contains('<tt:IPv4><tt:Enabled>true</tt:Enabled><tt:DHCP>true</tt:DHCP></tt:IPv4>'));
        request.response.write('<s:Envelope xmlns:s="http://www.w3.org/2003/05/soap-envelope" xmlns:tds="http://www.onvif.org/ver10/device/wsdl"><s:Body><tds:SetNetworkInterfacesResponse><tds:RebootNeeded>false</tds:RebootNeeded></tds:SetNetworkInterfacesResponse></s:Body></s:Envelope>');
      } else if (body.contains('GetNetworkInterfaces')) {
        request.response.write('<s:Envelope xmlns:s="http://www.w3.org/2003/05/soap-envelope" xmlns:tds="http://www.onvif.org/ver10/device/wsdl" xmlns:tt="http://www.onvif.org/ver10/schema"><s:Body><tds:GetNetworkInterfacesResponse><tds:NetworkInterfaces token="if0"><tt:IPv4><tt:Config><tt:DHCP>true</tt:DHCP><tt:FromDHCP><tt:Address>127.0.0.1</tt:Address><tt:PrefixLength>8</tt:PrefixLength></tt:FromDHCP></tt:Config></tt:IPv4></tds:NetworkInterfaces></tds:GetNetworkInterfacesResponse></s:Body></s:Envelope>');
      } else { request.response.statusCode = 400; }
      await request.response.close();
    });
    try {
      final result = await OnvifDeviceService().setDhcp(device(server.port), enabled: true);
      expect(result.verified, isTrue);
      expect(result.device.ipv4DhcpEnabled, isTrue);
      expect(result.device.networkInterfaceToken, 'if0');
    } finally { await subscription.cancel(); await server.close(force: true); }
  });

  test('blocks DHCP write when fresh camera identity does not match inventory', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var writes = 0;
    final subscription = server.listen((request) async {
      final body = await utf8.decoder.bind(request).join();
      request.response.headers.contentType = ContentType('application', 'soap+xml', charset: 'utf-8');
      if (body.contains('GetDeviceInformation')) {
        request.response.write('<s:Envelope xmlns:s="http://www.w3.org/2003/05/soap-envelope" xmlns:tds="http://www.onvif.org/ver10/device/wsdl"><s:Body><tds:GetDeviceInformationResponse><tds:Manufacturer>Test Vendor</tds:Manufacturer><tds:SerialNumber>different-camera</tds:SerialNumber><tds:HardwareId>test-hardware</tds:HardwareId></tds:GetDeviceInformationResponse></s:Body></s:Envelope>');
      } else if (body.contains('SetNetworkInterfaces')) {
        writes++;
        request.response.write('<SetNetworkInterfacesResponse/>');
      }
      await request.response.close();
    });
    try {
      await expectLater(
        OnvifDeviceService().setDhcp(device(server.port), enabled: true),
        throwsA(isA<OnvifException>()),
      );
      expect(writes, 0);
    } finally { await subscription.cancel(); await server.close(force: true); }
  });

  test('manual DNS change is verified using GetDNS read-back', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final subscription = server.listen((request) async {
      final body = await utf8.decoder.bind(request).join();
      request.response.headers.contentType = ContentType('application', 'soap+xml', charset: 'utf-8');
      if (body.contains('GetDeviceInformation')) {
        request.response.write('<s:Envelope xmlns:s="http://www.w3.org/2003/05/soap-envelope" xmlns:tds="http://www.onvif.org/ver10/device/wsdl"><s:Body><tds:GetDeviceInformationResponse><tds:Manufacturer>Test Vendor</tds:Manufacturer><tds:SerialNumber>test-serial</tds:SerialNumber><tds:HardwareId>test-hardware</tds:HardwareId></tds:GetDeviceInformationResponse></s:Body></s:Envelope>');
      } else if (body.contains('SetDNS')) {
        expect(body, contains('<tt:IPv4Address>1.1.1.1</tt:IPv4Address>'));
        request.response.write('<s:Envelope xmlns:s="http://www.w3.org/2003/05/soap-envelope" xmlns:tds="http://www.onvif.org/ver10/device/wsdl"><s:Body><tds:SetDNSResponse/></s:Body></s:Envelope>');
      } else if (body.contains('GetDNS')) {
        request.response.write('<s:Envelope xmlns:s="http://www.w3.org/2003/05/soap-envelope" xmlns:tds="http://www.onvif.org/ver10/device/wsdl" xmlns:tt="http://www.onvif.org/ver10/schema"><s:Body><tds:GetDNSResponse><tds:DNSInformation><tt:FromDHCP>false</tt:FromDHCP><tt:DNSManual><tt:Type>IPv4</tt:Type><tt:IPv4Address>1.1.1.1</tt:IPv4Address></tt:DNSManual></tds:DNSInformation></tds:GetDNSResponse></s:Body></s:Envelope>');
      } else { request.response.statusCode = 400; }
      await request.response.close();
    });
    try {
      final result = await OnvifDeviceService().setDns(device(server.port), fromDhcp: false, servers: const ['1.1.1.1']);
      expect(result.verified, isTrue);
      expect(result.device.ipv4DnsServer, '1.1.1.1');
    } finally { await subscription.cancel(); await server.close(force: true); }
  });

  test('reboot reports only accepted request and sends no follow-up write', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var calls = 0;
    final subscription = server.listen((request) async {
      calls++;
      final body = await utf8.decoder.bind(request).join();
      if (body.contains('GetDeviceInformation')) {
        request.response.headers.contentType = ContentType('application', 'soap+xml', charset: 'utf-8');
        request.response.write('<s:Envelope xmlns:s="http://www.w3.org/2003/05/soap-envelope" xmlns:tds="http://www.onvif.org/ver10/device/wsdl"><s:Body><tds:GetDeviceInformationResponse><tds:Manufacturer>Test Vendor</tds:Manufacturer><tds:SerialNumber>test-serial</tds:SerialNumber><tds:HardwareId>test-hardware</tds:HardwareId></tds:GetDeviceInformationResponse></s:Body></s:Envelope>');
        await request.response.close();
        return;
      }
      expect(body, contains('SystemReboot'));
      request.response.headers.contentType = ContentType('application', 'soap+xml', charset: 'utf-8');
      request.response.write('<s:Envelope xmlns:s="http://www.w3.org/2003/05/soap-envelope" xmlns:tds="http://www.onvif.org/ver10/device/wsdl"><s:Body><tds:SystemRebootResponse><tds:Message>Rebooting</tds:Message></tds:SystemRebootResponse></s:Body></s:Envelope>');
      await request.response.close();
    });
    try {
      final message = await OnvifDeviceService().reboot(device(server.port));
      expect(message, contains('accepted'));
      expect(calls, 2); // Fresh identity read, then one reboot write.
    } finally { await subscription.cancel(); await server.close(force: true); }
  });

  test('refresh records successful GetServices inventory evidence', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final subscription = server.listen((request) async {
      final body = await utf8.decoder.bind(request).join();
      request.response.headers.contentType = ContentType('application', 'soap+xml', charset: 'utf-8');
      if (body.contains('GetDeviceInformation')) {
        request.response.write('<s:Envelope xmlns:s="http://www.w3.org/2003/05/soap-envelope" xmlns:tds="http://www.onvif.org/ver10/device/wsdl"><s:Body><tds:GetDeviceInformationResponse><tds:Manufacturer>Oxita</tds:Manufacturer><tds:Model>Service test</tds:Model></tds:GetDeviceInformationResponse></s:Body></s:Envelope>');
      } else if (body.contains('GetServices')) {
        request.response.write('<s:Envelope xmlns:s="http://www.w3.org/2003/05/soap-envelope" xmlns:tds="http://www.onvif.org/ver10/device/wsdl"><s:Body><tds:GetServicesResponse><tds:Service><tds:Namespace>http://www.onvif.org/ver10/device/wsdl</tds:Namespace></tds:Service><tds:Service><tds:Namespace>http://www.onvif.org/ver10/media/wsdl</tds:Namespace></tds:Service></tds:GetServicesResponse></s:Body></s:Envelope>');
      } else {
        request.response.statusCode = 400;
      }
      await request.response.close();
    });
    try {
      final refreshed = await OnvifDeviceService().refresh(CameraDevice(
        id: '127.0.0.1', ipAddress: '127.0.0.1',
        deviceServiceUrl: 'http://127.0.0.1:${server.port}/onvif/device_service',
        discoverySources: const ['ONVIF WS-Discovery'],
      ));
      expect(refreshed.discoverySources, contains('ONVIF GetServices'));
      expect(refreshed.capabilities, contains('Service: Device'));
      expect(refreshed.capabilities, contains('Service: Media'));
    } finally { await subscription.cancel(); await server.close(force: true); }
  });

  test('compatibility evidence separates response, advertised and unimplemented operations', () {
    final entries = OperationCompatibility.evaluate(
      discoverySources: const ['ONVIF GetDeviceInformation'],
      capabilities: const ['Device', 'Media'],
    );
    OperationEvidence find(String label) => entries.singleWhere((e) => e.operation == label);
    expect(find('Read device information').status, OperationEvidenceStatus.deviceResponded);
    expect(find('Configure DHCP').status, OperationEvidenceStatus.authenticationNotVerified);
    expect(find('Discover ONVIF stream URI').status, OperationEvidenceStatus.implementedNotTested);
    expect(find('Manual RTSP playback').status, OperationEvidenceStatus.serviceNotReported);
    expect(find('Factory reset').status, OperationEvidenceStatus.serviceAdvertisedNotVerified);
    expect(find('Firmware upgrade').status, OperationEvidenceStatus.serviceAdvertisedNotVerified);
    expect(find('NVR channel management').status, OperationEvidenceStatus.notImplemented);
  });
}
