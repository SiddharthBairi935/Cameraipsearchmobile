# Physical camera validation matrix

A protocol simulator or mocked ONVIF response validates code paths, not a physical camera. Do not claim a vendor/model/firmware combination is supported until the corresponding physical test record is complete.

## Required record for each camera

| Field | Required value |
|---|---|
| Vendor and exact model | Full manufacturer/model identifier |
| Hardware revision | Label or device-reported value |
| Firmware | Full version/build string |
| Initial state | Factory-new, already activated, reset, unknown |
| Power/network | PoE injector/switch, link, VLAN and topology |
| Host | Android/iOS version, app build, selected interface and subnet |
| Discovery | ONVIF/Oxita/SSDP/TCP evidence and observed ports |
| Setup endpoint | HTTP/HTTPS URL, response, redirects and certificate outcome |
| Activation | Required/already active/unsupported/failed/completed with authoritative evidence |
| Identity | MAC, serial, manufacturer/model and stable ONVIF endpoint |
| Network read-back | IP, subnet mask, gateway, DNS and DHCP before/after |
| Result | Pass/fail/blocked/not testable plus diagnostics and reproduction steps |

## Required scenarios

- First-time activation, already-activated, wrong credentials, locked account and unsupported model.
- IP changes during setup; DHCP lease and static-IP transitions.
- Wrong subnet, duplicate IP, blocked services, VLAN isolation and local-network permission denial.
- ONVIF disabled, partial ONVIF and non-ONVIF camera.
- HTTP-only setup, valid HTTPS, invalid/self-signed certificate and cross-host redirect.
- Legacy camera pages requiring ActiveX/NPAPI or vendor utilities.
- App background/foreground, network interface changes, reboot, power interruption and cancellation.
- Verify post-setup identity and fresh ONVIF network read-back; missing fields remain unknown rather than being reported as unchanged.

## Release gate

Run dart format, flutter analyze, flutter test, Android build and iOS build. Physical compatibility remains **not validated** until a physical unit for each claimed model/firmware range has a completed record. Keep generic discovery support distinct from vendor-specific first-time activation support.
