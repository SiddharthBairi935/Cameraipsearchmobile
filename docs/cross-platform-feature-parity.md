# Desktop / Mobile Feature-Parity Matrix

This document is the cross-platform acceptance checklist for the desktop Qt application and Flutter mobile companion. "Equivalent" means the same user-visible outcome and safety policy, not identical UI widgets.

| Capability | Desktop | Mobile | Acceptance / known platform constraint |
|---|---|---|---|
| ONVIF WS-Discovery | Implemented | Implemented | Same discovery purpose; validate on real Wi-Fi, Ethernet and VLANs |
| Oxita UDP discovery (9988) | Implemented | Implemented | Same protocol contract; multicast/broadcast permissions vary by OS |
| SSDP / UPnP discovery | Implemented | Implemented | Same protocol; iOS multicast entitlement is a deployment prerequisite |
| Interface selection | Implemented | Implemented | Must use the selected interface or fail explicitly |
| TCP subnet scan | Implemented | Implemented | Common service-port set aligned; probes bind to selected local IPv4 source |
| Reachability checks | Implemented | Implemented | Selected-interface source binding; cancellation is best-effort between bounded connect attempts |
| Inventory, search and filters | Implemented | Implemented | Mobile keeps inventory-first model; current-run discovery count must not be confused with saved count |
| Manual add / rename / remove | Implemented | Implemented | Local inventory operations |
| Device details and capability evidence | Implemented | Implemented | Capability evidence is not vendor certification |
| Batch refresh / device information | Implemented | Implemented | Sequential/bounded operations with history |
| Static IPv4 | Implemented only where the OS probe can explicitly prove Clear; Windows/macOS may block | Implemented behind fail-closed preflight; current Android/iOS probes cannot prove Clear, so writes remain blocked | Fresh identity + interface profile read-back + conflict preflight; Unknown never becomes Clear |
| Bulk static IPv4 planning | Implemented only where the OS probe can explicitly prove Clear | Planner and sequential executor implemented; current Android/iOS probes cannot prove Clear, so writes remain blocked | Per-camera preflight immediately before each write; no automatic rollback |
| DHCP enable / disable | Implemented | Implemented | Correct ONVIF Set request hierarchy and read-back |
| DNS manual / DHCP | Implemented | Implemented | Strict unicast validation and explicit FromDHCP read-back |
| Reboot | Implemented | Implemented | Fresh identity check; accepted request is not proof reboot completed |
| Factory reset | Disabled pending model validation | Disabled pending model validation | Intentionally unavailable until exact model/firmware acceptance tests |
| Camera web interface / initialization | Embedded Qt browser; HTTP(S) endpoint probe across common and observed ports; post-setup identity rediscovery | Guided system-browser setup; bounded HTTP(S) response probe across common and observed ports; post-setup strong-identity rediscovery | Endpoint probing validates an HTTP response rather than inferring HTTP from an open TCP port; HTTPS is preferred, same-host redirects are resolved and cross-host redirects are rejected on mobile, and TLS validation is never bypassed. Browser launch is not proof of activation |
| Device persistence | Removed | Removed | Live device observations and operation history are process-memory only; no inventory database or backup/restore workflow |
| Operation history | Implemented | Implemented | Local, bounded history |
| Diagnostic export | Implemented | Implemented | Review/redaction before sharing; IP addresses may remain sensitive |
| Firmware package candidate validation | Implemented | Implemented | Metadata + SHA-256 only; no signature verification, flashing or recovery |
| Vendor-specific activation | Foundation only; no universal adapter | Not available | Requires authorized vendor SDK/protocol docs and exact-model testing |
| Live video / VMS recording | Not implemented in this device manager | Not implemented in this device manager | Separate VMS project scope |

## Conflict-detection platform policy

An IP address is considered clear only when a platform-specific duplicate-address detection backend returns explicit positive evidence of no conflict. A failed ping, TCP timeout, empty ARP cache, or lack of response is **not** proof that an address is free.

- Desktop Linux can return Clear only when the configured arping duplicate-address-detection implementation reports an explicit zero-response result.
- Desktop Windows can identify a positive ARP conflict with SendARP; no response remains Unknown.
- Desktop macOS currently remains Unknown until a validated native DAD backend is added.
- Android can identify positive reachability evidence as occupied; no response remains Unknown.
- iOS currently has no validated interface-scoped ARP/DAD API in this application and remains Unknown.

All Unknown results block static-IP writes. Do not weaken this policy merely to make the UI appear feature-complete. A native backend may be promoted to Clear only after packet-level and physical-network validation on supported OS versions and adapters.

## Release acceptance gates

1. Desktop Windows, Linux and macOS CI passes.
2. Mobile Flutter analyze/tests and Android build pass; iOS simulator build passes where the runner is available.
3. Physical camera tests cover CP PLUS, Prama and Hikvision models actually supported by the team; ONVIF conformance alone is not vendor certification.
4. Network tests cover Wi-Fi, Ethernet, multiple NICs, VLANs, firewalls, DHCP/static changes, duplicate IPs and loss of connectivity.
5. Any platform that cannot prove an address is clear continues to block the write.
