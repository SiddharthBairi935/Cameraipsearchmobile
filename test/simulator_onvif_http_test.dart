import 'dart:convert';
import 'dart:io';

import 'package:camera_ip_search_mobile/models/camera_device.dart';
import 'package:camera_ip_search_mobile/services/onvif_device_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/camera_simulator_fixtures.dart';

void main() {
  Future<void> serve(HttpServer server, String payload, {int status = HttpStatus.ok}) async {
    await for (final request in server) {
      await request.drain<void>();
      request.response.statusCode = status;
      request.response.headers.contentType = ContentType('application', 'soap+xml', charset: 'utf-8');
      try {
        request.response.write(payload);
        await request.response.close();
      } on SocketException {
        // The ONVIF client intentionally aborts an oversized response stream.
      } on HttpException {
        // The HTTP server may report the same expected client-side abort.
      }
    }
  }

  CameraDevice deviceFor(HttpServer server) => CameraDevice(
    id: '127.0.0.1',
    ipAddress: '127.0.0.1',
    deviceServiceUrl: 'http://127.0.0.1:${server.port}/onvif/device_service',
    discoverySources: const ['ONVIF WS-Discovery'],
  );

  test('rejects simulator SOAP faults without reporting refresh success', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final serving = serve(server, CameraSimulatorFixtures.soapFault);
    try {
      await expectLater(
        OnvifDeviceService().refresh(deviceFor(server)),
        throwsA(isA<OnvifException>().having((e) => e.message, 'message', contains('SOAP fault'))),
      );
    } finally {
      await server.close(force: true);
      await serving;
    }
  });

  test('aborts simulator SOAP responses larger than one MiB', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final oversized = '<s:Envelope xmlns:s="http://www.w3.org/2003/05/soap-envelope">${'x' * (2 * 1024 * 1024)}</s:Envelope>';
    final serving = serve(server, oversized);
    try {
      await expectLater(
        OnvifDeviceService().refresh(deviceFor(server)),
        throwsA(isA<OnvifException>().having((e) => e.message, 'message', contains('exceeds 1 MB'))),
      );
    } finally {
      await server.close(force: true);
      await serving;
    }
  });

  test('resolves a camera-local RTSP URI through ONVIF Media profiles', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final serving = () async {
      await for (final request in server) {
        final body = await request.cast<List<int>>().transform(utf8.decoder).join();
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentType =
            ContentType('application', 'soap+xml', charset: 'utf-8');
        if (request.uri.path == '/onvif/device_service' &&
            body.contains('GetCapabilities')) {
          request.response.write(
            '<s:Envelope xmlns:s="http://www.w3.org/2003/05/soap-envelope" '
            'xmlns:tds="http://www.onvif.org/ver10/device/wsdl" '
            'xmlns:tt="http://www.onvif.org/ver10/schema"><s:Body>'
            '<tds:GetCapabilitiesResponse><tds:Capabilities>'
            '<tt:Media><tt:XAddr>http://127.0.0.1:${server.port}/onvif/media_service</tt:XAddr></tt:Media>'
            '</tds:Capabilities></tds:GetCapabilitiesResponse>'
            '</s:Body></s:Envelope>',
          );
        } else if (request.uri.path == '/onvif/media_service' &&
            body.contains('GetProfiles')) {
          expect(body, contains('xmlns:tds="http://www.onvif.org/ver10/media/wsdl"'));
          request.response.write(
            '<s:Envelope xmlns:s="http://www.w3.org/2003/05/soap-envelope" '
            'xmlns:trt="http://www.onvif.org/ver10/media/wsdl"><s:Body>'
            '<trt:GetProfilesResponse><trt:Profiles token="profile-main" />'
            '</trt:GetProfilesResponse></s:Body></s:Envelope>',
          );
        } else if (request.uri.path == '/onvif/media_service' &&
            body.contains('GetStreamUri')) {
          request.response.write(
            '<s:Envelope xmlns:s="http://www.w3.org/2003/05/soap-envelope" '
            'xmlns:trt="http://www.onvif.org/ver10/media/wsdl" '
            'xmlns:tt="http://www.onvif.org/ver10/schema"><s:Body>'
            '<trt:GetStreamUriResponse><trt:MediaUri>'
            '<tt:Uri>rtsp://127.0.0.1:554/stream1</tt:Uri>'
            '</trt:MediaUri></trt:GetStreamUriResponse>'
            '</s:Body></s:Envelope>',
          );
        } else {
          request.response.statusCode = HttpStatus.notFound;
        }
        await request.response.close();
      }
    }();

    try {
      final device = deviceFor(server);
      final uri = await OnvifDeviceService().getStreamUri(device);
      expect(uri.toString(), 'rtsp://127.0.0.1:554/stream1');
    } finally {
      await server.close(force: true);
      await serving;
    }
  });

  test('accepts valid simulator SOAP identity response', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final serving = serve(server, CameraSimulatorFixtures.soapDeviceInformation());
    try {
      final result = await OnvifDeviceService().refresh(deviceFor(server));
      expect(result.manufacturer, 'Oxita');
      expect(result.model, 'Simulator');
      expect(result.serialNumber, 'SIM-0001');
    } finally {
      await server.close(force: true);
      await serving;
    }
  });
}