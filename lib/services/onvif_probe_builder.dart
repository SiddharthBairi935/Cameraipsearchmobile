class OnvifProbeBuilder {
  const OnvifProbeBuilder._();

  /// Builds typed and untyped WS-Discovery probes. Some cameras only respond
  /// to the untyped compatibility probe, so both are sent on each interface.
  static List<String> buildProbes(String messageIdPrefix) {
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
      build('$messageIdPrefix-typed', type: 'dn:NetworkVideoTransmitter'),
      build('$messageIdPrefix-broad'),
    ];
  }
}
