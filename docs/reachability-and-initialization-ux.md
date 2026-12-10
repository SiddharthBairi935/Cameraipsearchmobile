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
4. Open the camera's own setup page. The current mobile workflow opens the system browser; embedded webview parity remains a follow-up and must not weaken TLS or host restrictions.
5. Ask the user to return after completing the camera's documented setup.
6. Start fresh discovery on the selected interface and match stable identity evidence.
7. Report identity match, reachability-only, no match or timeout distinctly. Never infer activation from a page launch or same-IP response.

## Vendor activation

Do not send undocumented vendor activation requests. Add vendor-specific activation only from official protocol/SDK documentation or an authorized SDK, with tests and explicit model/firmware coverage. Generic ONVIF support does not imply first-time activation support.

## Validation

Run dart format, flutter analyze and flutter test. Verify on Android and iOS physical devices, including permission denial, background/foreground, interface changes, IP change after setup, and unavailable/legacy camera web pages.
