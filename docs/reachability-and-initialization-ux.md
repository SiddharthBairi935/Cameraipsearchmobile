# Reachability and guided initialization parity

The mobile companion follows the same status and safety contract as desktop.

## Status contract

- Reachable: green label; a tested TCP service accepted a connection.
- Not reachable: red label; no tested TCP service responded. The result is not proof that the camera is powered off.
- Not checked / unknown: neutral; permission required: amber.
- Never communicate state by colour alone.

## Recovery guidance

When a device is not reachable, show camera power/PoE and link checks, selected network interface, compatible IPv4 subnet, IP conflict and VLAN/firewall checks, and a model-manual warning before changing adapter settings. State explicitly that a TCP timeout can be caused by a blocked or disabled service.

## Initialization workflow

1. Select a current live candidate.
2. Refresh available ONVIF identity and network information.
3. Probe and validate an HTTP(S) setup endpoint on the selected device host.
4. Open the camera's own setup page in the in-app WebView. Top-level navigation is restricted to the selected camera host and HTTP/HTTPS schemes; user-info URLs and external top-level hosts are blocked. A self-signed certificate for the selected camera requires explicit one-time user approval; other certificate errors remain blocked. Embedded subresources are not fully sandboxed by the current cross-platform WebView plugin. Android cleartext HTTP is enabled app-wide in the generated manifest for legacy camera pages, so prefer HTTPS and use HTTP only on a trusted local network.
5. Ask the user to return after completing the camera's documented setup.
6. Start fresh discovery on the selected interface and match stable identity evidence. After identity matching, refresh ONVIF device information and record a network read-back comparison for IP address, subnet mask, gateway, DNS and DHCP when both baseline and fresh values are known.
7. Report identity match, reachability-only, no match or timeout distinctly. Never infer activation from a page launch or same-IP response.

## Vendor activation

Do not send undocumented vendor activation requests. Add vendor-specific activation only from official protocol/SDK documentation or an authorized SDK, with tests and explicit model/firmware coverage. Generic ONVIF support does not imply first-time activation support.

## Native vendor adapters

The mobile app must not pretend that a desktop vendor SDK is portable to Android/iOS. Each adapter must declare its supported platform, vendor, model family and firmware range; use only an official, licensed SDK/API; and return an explicit unsupported result outside that matrix. Shared initialization verification remains separate from vendor activation. The desktop C++ repository already has a `CameraInitializationAdapter` interface and ambiguity-safe registry; a concrete vendor adapter is not enabled until SDK access, license review and model/firmware tests are complete.

## Physical validation matrix

Record, for every tested camera: vendor, exact model, hardware revision, firmware build, reset/activation state, PoE/power method, switch/VLAN, client OS and version, interface/subnet, discovery protocol, setup URL/scheme, activation result, post-setup identity evidence, and network read-back (IP/mask/gateway/DNS/DHCP). Include a no-camera simulator/fixture test for protocol parsers, but never count it as physical vendor validation. Test successful activation, already-active, wrong password, unsupported model, timeout, changed IP, DHCP/static transitions, blocked ports, certificate errors and legacy browser pages.

## Validation

Run dart format, flutter analyze and flutter test. Verify on Android and iOS physical devices, including permission denial, background/foreground, interface changes, IP change after setup, and unavailable/legacy camera web pages. Verify that external top-level redirects are blocked and self-signed camera certificates require explicit approval. Separately review third-party subresource requests because the current plugin does not expose a cross-platform request allowlist.


## Vendor-specific activation evidence reviewed (2026-12-10)

| Vendor | Public evidence found | Engineering decision |
|---|---|---|
| Hikvision | The official South Asia HiTools catalogue describes HiTools Delivery as integrating SADP device discovery, one-click activation, network configuration and password reset; the catalogue also lists Device Network SDK packages for Windows and Linux. The official camera manual describes LAN activation by selecting a device and setting a new password, with the PC and camera on the same subnet. | A real vendor-specific integration path exists, but do not copy undocumented wire behavior. Obtain and review the SDK package and its Materials License Agreement, identify the supported SDK APIs and OS/CPU coverage, then implement an optional desktop adapter with mock-backed tests. Mobile support must use a supported API or documented device web flow; do not assume the desktop SDK works on Android/iOS. |
| CP PLUS | A CP PLUS-branded camera quick-start guide available through a third-party document mirror describes IP Finder/web-interface initialization on select models and requires the PC and camera to share a subnet. | This supports a guided IP Finder/web setup fallback, not a universal activation protocol. Obtain the exact official SDK/protocol documentation from CP PLUS before implementing a native activation adapter. Model coverage must remain explicit. |
| Prama | Prama's official download centre exposes an SDK download category, but the public listing reviewed did not provide an activation protocol/API contract or model/firmware coverage. | Request the relevant SDK, license and activation documentation through the official partner/support channel. Do not infer compatibility from the existence of an SDK category. |

### Source links

- Hikvision official HiTools / SDK catalogue: https://pro-av.hikvision.com/sa/support/tools/hitools/
- Hikvision official Network Camera User Manual (activation via SADP and web browser): https://assets.hikvision.com/prd/normal/all/doc/m000000187/UD28967B-E_Network-Camera_User-Manual_5.7.20_20260528.pdf
- CP PLUS camera quick-start guide copy (third-party mirror; obtain the current official revision before product certification): https://device.report/m/c100b1f50264007b045c352febd47df5ee00ea4a67a8892cc99328c3163d0644
- Prama official downloads / SDK category: https://www.pramaindia.in/support/download/client-software/

**Current implementation status:** this sprint does not claim a native CP PLUS, Prama or Hikvision activation adapter. Hikvision is the clearest next native-adapter candidate, subject to SDK license review, package access, platform support and model/firmware tests. The camera's own setup page remains the safe cross-vendor fallback.
