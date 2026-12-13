# Oxita vendor-neutral initialization engine

The desktop and mobile apps use separate native implementations with matching status semantics. Desktop remains C++20/Qt6; mobile remains Flutter/Dart. No shared native runtime is introduced.

## Current implementation contract

- Discover and identify devices using existing ONVIF/Oxita discovery and device-information services.
- Select one unambiguous protocol adapter by priority. Equal-priority matches are rejected.
- Generic ONVIF readiness assessment refreshes device information, advertised capabilities/services, network interfaces and DNS when the camera responds.
- Preserve unknown devices in the live discovery view; absence of an adapter is not a reason to hide a device.
- Report actual successful read operations separately from operations that the application merely implements.
- Keep first-time activation and initial password creation unavailable until a documented, licensed vendor workflow is implemented.
- Never mark a camera initialized merely because it was discovered or accepted a SOAP request.

## Status semantics

- Unsupported: no unambiguous supported protocol adapter matched.
- Partially supported: one or more read/configuration operations are available but activation or another required step remains unverified.
- Ready for configuration: reserved for a successful device-side preflight of the exact requested operation.
- Initialized: reserved for independently verified completion of every required step.
- Failed: the attempted assessment or operation failed; retain the actual observed state.

## Vendor support

CP PLUS, Prama, Hikvision and Dahua are adapter targets, not claims of complete activation support. A concrete vendor adapter requires official API/SDK/protocol documentation, licensing review, exact model/firmware compatibility evidence, and physical-device tests. Unknown manufacturers use generic ONVIF fallback when a safe service endpoint is advertised.

## Security

Credentials are session-only by default; only explicitly opted-in accounts are stored in Android Keystore / iOS Keychain. Credentials must never enter logs or operation history. Sensitive writes require strong identity (MAC or manufacturer plus serial), network preflight, address-conflict checks, and post-write rediscovery/read-back of IP, subnet, gateway, DNS and DHCP. Do not weaken TLS validation globally or follow cross-host redirects. Reboot and factory reset remain explicit confirmed actions.

## Qualification

Simulator tests validate parsing and state transitions only. They do not certify vendor activation, password creation, firmware operations or physical network-write interoperability. Publish support claims only with exact vendor/model/hardware/firmware, protocol version, test date, operations tested and read-back evidence.
