# Mobile device initialization

## User workflow

This workflow is available from the selected-device details for each discovered candidate, not only cameras that already expose ONVIF.

1. Discover devices on the selected local IPv4 interface.
2. Open any discovered device and choose **Initialize device**.
3. Oxita enriches ONVIF identity when available, then opens the detected camera web endpoint in the operating-system browser.
4. The user completes the camera's first-time activation/setup in the camera's own interface.
5. The user returns to Oxita and requests a fresh discovery.
6. Oxita verifies the same physical camera by serial number, hardware ID, or MAC address when one is available. If none is available, same-IP rediscovery is recorded as reachability only and is never reported as verified identity or successful activation.

## What is implemented in this mobile sprint branch

- Initialization can be started from a discovered device even when ONVIF identity enrichment is unavailable.
- The browser URL prefers a discovered HTTPS/HTTP web port (443, 80, 8080, 8000), falling back to the standard HTTP endpoint when no web port was detected.
- ONVIF devices are refreshed before opening setup to collect manufacturer, model, firmware, serial number, hardware ID and network information where exposed.
- After setup, the app runs fresh discovery and attempts strong identity matching.
- Missing identity evidence does not block opening setup, but it also cannot produce a successful initialization result.
- The flow records setup-opened, verification-pending, timeout, identity-matched and reachability-only outcomes in operation history.
- The existing verified ONVIF network operations remain available from the Configure tab.

## Important protocol boundary

ONVIF does not define one universal first-time activation/password-creation command for all camera vendors. Discovery, ONVIF device information and standard network configuration are not equivalent to vendor activation.

The current guided flow delegates vendor-specific activation to the camera's own web setup page. A fully in-app activation wizard requires a verified adapter for each supported product family and firmware generation, based on authorized vendor protocol documentation or SDKs and physical-device tests. Do not guess activation endpoints, default credentials, challenge algorithms, or security bypasses.

## Vendor adapter acceptance requirements

For every claimed CP PLUS, Prama, Hikvision, or other model/firmware combination, record:

- Exact model, hardware revision, region and firmware version.
- Whether the camera is factory-new, inactive, activated, or password-recovery locked.
- Supported activation transport and authenticated request format.
- Password policy and secure credential handling.
- Network configuration operations and read-back behavior.
- Reboot/reconnect behavior and stable identity fields.
- Negative tests for wrong credentials, malformed requests, unsupported firmware, duplicate IPs and interrupted connectivity.

Until those tests pass, the app must display the adapter as unsupported or guided-web-setup-only. It must never label a camera initialized merely because a browser was opened or the IP responded.

## Release gates

- Flutter analyze and unit/widget tests pass.
- Android debug build succeeds; iOS build and local-network permission behavior are validated where available.
- Physical testing covers each explicitly supported camera model and firmware.
- Test same-subnet, out-of-subnet, DHCP, static IP, duplicate IP, camera IP change, no ONVIF, no web UI, invalid TLS and missing identity cases.
- Activation success requires a vendor-specific postcondition or a documented device response plus read-back; otherwise report **Setup completed by user — activation not independently verified**.
