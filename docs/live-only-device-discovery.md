# Live-only device discovery (historical milestone)

**Status:** This document records an earlier live-only design milestone. It is superseded by the current app-private JSON saved inventory and bounded operation-history implementation described in [desktop-main-parity.md](desktop-main-parity.md) and [cross-platform-feature-parity.md](cross-platform-feature-parity.md). Do not use this historical checklist as the current persistence requirement.

Oxita Camera IP Search is a live network scanner, not a persistent inventory manager.

- Remove Saved Inventory, inventory backup/restore, saved-device CRUD and database persistence of discovered or manual device records.
- Keep device observations and operation history in memory only. Do not create, open, migrate or write a database for discovery/session data.
- Start every new scan with an empty result set. Stopping/cancelling clears results and selection.
- Run recurring ONVIF/Oxita/SSDP discovery cycles while the live scan is active. The first cycle also starts one automatic TCP sweep per live session, using native OS interface address/prefix details; it must never guess a /24 prefix. Subnets up to 4,096 hosts are scanned in full, and larger subnets use a 4,096-address window around the local address. A manual CIDR scan remains available when native prefix details are unavailable. Remove protocol observations after 20 seconds without a valid response; retain TCP-only candidates for two minutes and never expire them while their subnet sweep is still active.
- App backgrounding/exit ends the session and cancels both protocol discovery and any TCP sweep; relaunch starts empty.
- Manual IP candidates remain session-only.
- Camera initialization stays available from a live result and must not depend on a persistent inventory record.
- OS secure credential storage may remain separate from discovered-device persistence.

Acceptance: cold launch empty; current responders appear; disconnected devices expire; stop clears; next scan is fresh; restart is empty; no SQLite inventory database is created; initialization remains accessible; desktop/mobile lifecycle semantics match.


## Automatic subnet sweep behavior

- The main Discover action runs ONVIF WS-Discovery, Oxita UDP 9988 and SSDP/UPnP probes, then starts a TCP service sweep for each eligible IPv4 subnet on the selected interface or all active interfaces.
- Subnet masks/prefixes are obtained through the generated native interface bridge (getNetworkInterfaceDetails). The app does not infer /24 from an IP address.
- The sweep checks common TCP camera, management, printer and computer service ports. UDP SSDP port 1900 is not treated as a TCP service.
- A TCP responder is added as an unverified candidate and retains its interface name and responding ports. Port reachability alone never proves camera identity.
- The automatic sweep runs once per live session, not once per recurring multicast refresh cycle. Stop/cancel invalidates the session generation and stops pending host probes.
- If the native interface bridge is missing, unavailable or returns no verified prefix, protocol discovery continues and the status explains that the operator must use the manual CIDR scan. This is a diagnostic fallback, not a silent zero-device result.
- The current mobile sweep scans all hosts on subnets up to 4,096 usable addresses and a 4,096-address window around the device on larger subnets. Larger networks require explicit range planning for full coverage.
- Physical validation is still required: Android multicast permission/lock behavior, iOS local-network permission and multicast entitlement/provisioning, Wi-Fi client isolation, VLAN boundaries and camera-specific service ports can all affect discovery.

## Discovery reliability milestone — implementation status

The desktop and mobile scanners now share these explicit rules:

- A protocol response (ONVIF, Oxita UDP or SSDP/UPnP) is retained as identity evidence; a TCP-only response remains an unverified reachable-host candidate.
- Interface prefixes must come from the operating system. The mobile app must not infer a `/24` mask from an IPv4 address.
- Multi-interface scans bind TCP connections to the selected local IPv4 source address where the platform supports it.
- Repeated observations are merged into a live session; saved inventory is not hydrated by discovery.
- Overlapping mobile subnet targets are deduplicated by host address within the automatic sweep. The desktop scanner deduplicates each host/port probe across overlapping interface ranges.
- Scan windows are configurable in the scanning service and capped at 4,096 hosts per target by default. Full scans larger than the configured safety limit are rejected rather than silently truncated.
- Cancellation and app shutdown invalidate the active session; pending work must stop and sockets must be closed.

### Release blockers still requiring implementation or verification

- Desktop and mobile need a single operator-visible scan-scope control with matching limits and explicit full-subnet confirmation.
- Interface selection must expose adapter type, IPv4 address/prefix, route ambiguity and VPN/virtual-adapter warnings. A source bind is necessary but does not by itself prove the operating system selected the intended physical route.
- HTTP/HTTPS and RTSP probes must be integrated into the discovery pipeline as bounded, non-authenticating fingerprints. They must never follow arbitrary SSDP LOCATION or ONVIF XAddr URLs without host validation.
- Device classification must be confidence-labelled and vendor-neutral. Port-only evidence must not upgrade a host to a confirmed camera.
- Per-host MAC/hostname enrichment is platform-dependent; missing metadata must be shown as unavailable, not fabricated.
- Integration fixtures must cover ONVIF ProbeMatch, SSDP M-SEARCH response, Oxita UDP, HTTP status/banner, RTSP OPTIONS, malformed/oversized responses, duplicate identity and conflicting MAC/IP observations.
- Performance tests must measure worst-case scan duration, socket concurrency, cancellation latency and memory on `/16`, `/20`, `/23`, `/24` and `/30` test networks.
- Windows/macOS/Linux firewall and permission behavior, Android multicast behavior, iOS local-network permissions/entitlement, Wi-Fi isolation and VLAN boundaries require real-device validation.

A green CI run validates code and simulator fixtures only. It does not certify discovery on every camera model, firmware, network topology or operating system.