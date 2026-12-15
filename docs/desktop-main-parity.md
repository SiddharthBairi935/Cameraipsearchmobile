# Desktop main → mobile parity

**Current source of truth:** [Cross-platform feature-parity matrix](cross-platform-feature-parity.md). This page summarizes the mobile companion as of the December 13, 2026 production-readiness audit.

## Current mobile parity

The Flutter app now includes the desktop device-manager workflows adapted to a phone layout:

- ONVIF WS-Discovery, Oxita UDP Contract B and SSDP/UPnP discovery.
- Automatic fast-only subnet TCP sweep across active IPv4 interfaces (up to 512 hosts each), plus explicit selected-subnet deep scans, device reachability, search, filters and evidence-based classification.
- Session-only live device list plus a separate app-private JSON saved inventory and bounded operation history (up to 250 records), CSV export and diagnostics. The app does not claim encrypted-database storage or backup/restore.
- Device information, capabilities, services and network-interface reads.
- Static IPv4, DHCP, DNS, reboot and the sequential bulk static-IP planner.
- Camera setup workflow: open the camera page in the in-app WebView, then rediscover and verify the selected camera. Strong identity for sensitive writes must be MAC or manufacturer + serial; an endpoint or hardware ID alone is not sufficient.
- Device / Network / Storage configuration sections and Details / Configure / History inspector.

The phone layout intentionally uses an inventory-first screen and a bottom-sheet inspector rather than copying the desktop splitter and table geometry.

## Safety implementation

- ONVIF DHCP SetNetworkInterfaces requests now put DHCP directly under IPv4, as required by the ONVIF Set request schema.
- Static IPv4 verifies address, prefix, DHCP-disabled state, interface token and requested gateway through read-back.
- Before static IPv4, DHCP, DNS, reboot, factory-reset and the post-address-change gateway write, the app freshly verifies serial, hardware ID or the selected-interface MAC. Missing or changed identity blocks the write.
- DNS accepts only unique unicast IPv4 server addresses and requires an explicit GetDNS FromDHCP read-back state.
- Single-camera and bulk static-IP writes use fail-closed conflict preflight. Android positive interface-scoped reachability evidence is treated as occupied; no response remains Unknown. iOS remains Unknown. Neither platform reports Clear because the current public mobile APIs do not expose a validated ARP duplicate-address-detection backend.
- Subnet TCP and reachability probes bind to the selected local source address. Reachability cancellation is bounded by short connection timeouts and cancellation checks between ports.
- Native Android/iOS interface bridges provide IPv4 prefix information for subnet auto-detection.
- Live device observations remain session-only. A separate JSON saved inventory and operation history are persisted in app-private storage; writes are serialized and discovery-driven inventory persistence is debounced. Backup/restore is not implemented.

## Platform-specific differences and limits

- Mobile opens the camera setup page in an in-app WebView. A self-signed camera certificate requires explicit one-time approval. Top-level navigation is host-restricted, but subresource requests are not fully sandboxed by the current cross-platform WebView plugin.
- Android and iOS cannot currently prove an IPv4 address is clear through a validated ARP DAD API. No response is not evidence of an unused address, so static-IP writes remain blocked on Unknown.
- iOS multicast discovery requires Apple's multicast entitlement and a correctly provisioned physical-device build.
- Factory reset remains disabled pending exact-model/firmware validation on both platforms.
- Firmware package validation checks metadata and hashes only; neither app flashes firmware or verifies vendor signatures.
- ONVIF capability/service evidence is not vendor certification. Physical tests on supported CP PLUS, Prama and Hikvision models remain required.

## Release acceptance

A green preview build is not a signed production release. The generated Android/iOS runner projects must be bootstrapped, signed release workflows and store metadata are still required, and iOS multicast entitlement approval plus physical-device tests remain external release gates.

Use the release gates in [cross-platform feature parity](cross-platform-feature-parity.md). Green CI is necessary but does not replace physical-device tests across Wi-Fi, Ethernet, multiple NICs, VLANs, firewall configurations, duplicate-IP scenarios, camera reboot and static-IP reconnection.
