# Oxita Camera IP Search Mobile

Flutter/Dart Android and iOS companion to the [Oxita Camera IP Search desktop application](https://github.com/Karishma6543/camera-ip-search).

The mobile app uses native mobile navigation and local-first networking. Discovery, inventory, and supported camera operations run on the phone against the user's local network. There is no hosted backend or cloud service required for local discovery.

## Desktop source of truth

Mobile parity is tracked against the current desktop `main`, not a frozen historical PR. The PR #17 workspace redesign (compact inventory, consolidated Details / Configure / History inspector, and dark Oxita graphite/charcoal palette) remains the visual and workflow baseline; subsequent desktop-main capabilities are mapped in [desktop-to-mobile parity](docs/desktop-main-parity.md).

The desktop app is C++20 / Qt 6 and the mobile app is a separate Flutter/Dart implementation; desktop Qt code and UI are not reused. Both current applications store confirmed inventory and bounded operation history in app-private JSON files; neither currently provides application-managed backup/restore. The mobile layout follows native phone patterns while preserving the desktop workspace hierarchy.

## Implemented mobile capabilities

- ONVIF WS-Discovery and Oxita Contract B UDP discovery.
- SSDP/UPnP M-SEARCH parsing with bounded response size, sender-IP binding, and no fetching of untrusted LOCATION URLs.
- Evidence-based device classification (Camera, NVR, Router, Switch, Printer, Computer, Unknown) with confidence labels.
- Selectable active IPv4 interfaces, subnet scanning, TCP reachability checks, progress and cancellation.
- Primary Discover performs a fast-only TCP sweep of up to 512 hosts per active IPv4 interface. The explicit selected-subnet scan adds the deep port set and uses a 512-host window; TCP-only results remain unverified candidates.
- ONVIF device-information, capabilities, service inventory, network-interface and DNS reads, including HTTP Basic/Digest challenge handling and WS-Security UsernameToken PasswordDigest retry.
- Local app-private JSON saved inventory and bounded operation history, search and filters, CSV export and diagnostics. Live observations remain session-only; inventory/history writes are serialized, discovery-driven inventory saves are debounced, and session-scoped interface tokens are not restored. Backup/restore is not implemented.
- Camera initialization opens the camera setup page in an in-app WebView, then runs fresh discovery and matches the same camera by stable identity evidence. Top-level navigation is restricted to the selected camera host; self-signed camera TLS requires explicit one-time approval. Embedded subresource requests are not fully sandboxed by the current Flutter WebView plugin.
- Native Android/iOS interface bridges report IPv4 prefix information for subnet auto-detection; TCP subnet and reachability probes bind to the selected source address.
- Guarded ONVIF static-IPv4 and DHCP configuration with fresh serial / hardware ID / MAC identity checks. Static IPv4 read-back verifies address, prefix, DHCP-disabled state, interface token and requested gateway. DNS uses strict unique-unicast validation and explicit GetDNS FromDHCP-mode read-back; reboot requires explicit confirmation.
- Mobile-native navigation, responsive layouts, dialogs and confirmation flows.
- Dark Oxita graphite workspace theme, compact device inventory, and a selected-device bottom-sheet inspector with Details, Configure (Device / Network / Storage) and History tabs.
- Devices is the initial landing screen; five primary navigation destinations keep the phone layout compact. Saved devices, History and Settings are grouped under More.

### Known mobile parity gaps

- DHCP and DNS writes now use ONVIF requests with read-back verification; reboot requires explicit confirmation and records request acceptance only.
- Operation-level compatibility evidence is available in the Maintenance workspace; advertised service categories are not treated as proof of operation support.
- Factory reset remains disabled to match desktop policy until exact-model/firmware support, authorization and recovery behavior are verified.
- Mobile includes single and sequential bulk static-IPv4 workflows. Android can report positive interface-scoped reachability evidence as occupied, but Android/iOS public app APIs do not provide a validated ARP duplicate-address-detection result that proves an address Clear. No response remains Unknown and blocks writes; never treat silence as a free address.
- Desktop uses a resizable side-by-side inventory/inspector. Mobile intentionally uses a touch-friendly bottom-sheet inspector instead.
- Camera initialization opens the setup page in an in-app WebView, then runs fresh discovery and verifies the same camera by strong identity evidence. A self-signed certificate for the selected camera requires explicit one-time approval; other certificate errors are blocked.

Ported classification and discovery are triage features, not vendor certification. TCP-only scans can miss UDP-only devices. Link-local discovery does not cross routers or VLANs.

## Security and credential handling

- Camera credentials are session-only by default. Users may opt in to Android Keystore / iOS Keychain storage during authentication.
- Saved accounts can be reviewed and removed in Settings; secure-storage failures never fall back to plaintext.
- No plaintext fallback is permitted if a future secure-vault provider is unavailable.
- Diagnostic redaction is best-effort; users must inspect support bundles before sharing.
- See [mobile security and privacy review](docs/security-and-privacy-review.md) and [credential-storage design](docs/credential-storage-mobile.md).

## Platform requirements and limitations

The Android/iOS runner folders are generated by the bootstrap script and are not committed. Run the script before local native builds. The bootstrap script pins the generated Android runner to the Flutter 3.50 template toolchain: Gradle 9.5.0, Android Gradle Plugin 9.3.1, and Kotlin Gradle Plugin 2.4.20 (Java 17). This avoids retaining older Gradle versions when the runner was first generated with an earlier Flutter SDK. Android cleartext HTTP is enabled app-wide in the generated manifest for legacy camera setup pages; use HTTPS wherever available and only open HTTP camera pages on a trusted local network.

### Android
The bootstrap script generates the Android runner and local-network permission bridge. It requests Android 17/API 37 local-network permission when applicable and manages a Wi-Fi multicast lock. Physical-device testing is still required across Android versions, phone vendors, Wi-Fi access points, Ethernet adapters and VLAN/firewall configurations.

### iOS
The bootstrap script adds the local-network usage description. ONVIF/SSDP multicast discovery requires Apple's multicast networking entitlement and a correctly provisioned build. Entitlement approval and physical-device validation remain release gates.

## Setup

Requirements: Flutter stable, Android Studio for Android, and macOS/Xcode for iOS.

```bash
bash tool/bootstrap_platforms.sh
flutter pub get
flutter analyze
flutter test
flutter run
```

## CI and artifacts

Flutter CI runs dependency resolution, static analysis, tests, Android runner generation and an Android debug APK build. A separate preview-artifact workflow builds an unsigned iOS simulator app. The debug APK is uploaded as a short-lived CI artifact for manual device testing; it is not a signed production release.

The manual/tag-triggered mobile artifact workflow creates an Android debug APK and an unsigned iOS simulator app bundle for evaluation. These are preview artifacts only—not Play Store/App Store submissions, signed releases, or production installers. See [mobile release engineering](docs/release-engineering-mobile.md).

The desktop PR #15 security workflow introduced CodeQL and dependency-review gates. CodeQL does not currently analyze Dart source; mobile CI therefore relies on Flutter analysis/tests, dependency automation/review and explicit platform-security review rather than claiming Dart CodeQL coverage.

## Validation status

Automated Flutter analysis/tests, Android debug builds and iOS no-code-sign builds are CI-validated on the exact commit shown in the Actions run. Green CI is not proof of camera interoperability. Physical Android/iOS discovery, iOS multicast entitlement, real-camera ONVIF behavior, secure-vault backup/reinstall behavior, network-changing operations, signing and release certification remain separate gates.

See [desktop-to-mobile parity](docs/desktop-main-parity.md), [security review](docs/security-and-privacy-review.md), and [mobile release engineering](docs/release-engineering-mobile.md).


## Multi-camera static IPv4

The mobile app now includes a sequential bulk assignment workflow: select cameras, build a range plan, review per-camera preflight, confirm, and then re-check each proposed address immediately before its ONVIF write. Each camera's result is recorded separately and the inventory is updated only after the ONVIF service verifies the new address.

**Safety limitation:** current Android probing treats a responding address as occupied and a silent address as unknown; iOS has no validated interface-scoped probe. Neither platform treats silence as proof of availability. Therefore the apply confirmation is shown only if every target returns an explicit `clear` result, which current platform builds do not yet produce. The workflow is implemented, but bulk writes remain intentionally blocked until a real ARP/DAD backend is validated on physical devices.
