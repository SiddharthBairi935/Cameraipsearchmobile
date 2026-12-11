# Live-only device discovery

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
