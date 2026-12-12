import 'dart:math';

class OnvifProbeBuilder {
  const OnvifProbeBuilder._();

  static String _newUuidUrn() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((value) => value.toRadixString(16).padLeft(2, '0')).join();
    final uuid = hex.substring(0, 8) + '-' + hex.substring(8, 12) + '-' +
        hex.substring(12, 16) + '-' + hex.substring(16, 20) + '-' + hex.substring(20);
    return 'urn:uuid:' + uuid;
  }

  /// Builds typed and untyped WS-Discovery probes. Each MessageID is a
  /// standards-shaped UUID URN; some cameras only answer the untyped probe.
  static List<String> buildProbes() {
    String build(String messageId, {String? type}) {
      final types = type == null ? '' : '<d:Types>$type</d:Types>';
      return '''<?xml version="1.0" encoding="UTF-8"?>
<e:Envelope xmlns:e="http://www.w3.org/2003/05/soap-envelope"
 xmlns:w="http://schemas.xmlsoap.org/ws/2004/08/addressing"
 xmlns:d="http://schemas.xmlsoap.org/ws/2005/04/discovery"
 xmlns:dn="http://www.onvif.org/ver10/network/wsdl">
 <e:Header><w:MessageID>$messageId</w:MessageID>
 <w:To>urn:schemas-xmlsoap-org:ws:2005:04:discovery</w:To>
 <w:Action>http://schemas.xmlsoap.org/ws/2005/04/discovery/Probe</w:Action></e:Header>
 <e:Body><d:Probe>$types</d:Probe></e:Body>
</e:Envelope>''';
    }

    return [
      build(_newUuidUrn(), type: 'dn:NetworkVideoTransmitter'),
      build(_newUuidUrn()),
    ];
  }
}
