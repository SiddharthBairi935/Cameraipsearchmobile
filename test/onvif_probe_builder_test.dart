import 'package:flutter_test/flutter_test.dart';
import 'package:xml/xml.dart';
import 'package:camera_ip_search_mobile/services/onvif_probe_builder.dart';

void main() {
  test('builds typed and untyped probes with distinct valid UUID message IDs', () {
    final probes = OnvifProbeBuilder.buildProbes();
    expect(probes, hasLength(2));

    final typed = XmlDocument.parse(probes[0]);
    final broad = XmlDocument.parse(probes[1]);
    final typedElements = typed.descendants.whereType<XmlElement>();
    final broadElements = broad.descendants.whereType<XmlElement>();
    expect(typedElements.any((element) =>
        element.name.local == 'Types' &&
        element.innerText == 'dn:NetworkVideoTransmitter'), isTrue);
    expect(broadElements.any((element) => element.name.local == 'Types'), isFalse);

    final ids = [typed, broad].map((document) => document.descendants
        .whereType<XmlElement>()
        .where((element) => element.name.local == 'MessageID')
        .single.innerText).toList();
    expect(ids.toSet(), hasLength(2));
    for (final id in ids) {
      expect(RegExp(r'^urn:uuid:[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')
          .hasMatch(id), isTrue);
    }
  });
}
