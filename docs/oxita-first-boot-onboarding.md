# Oxita first-boot onboarding in the mobile Device Manager

## Current supported path

1. Mobile discovery sends the version-1 Oxita Contract B UDP probe on UDP/9988 over eligible local IPv4 interfaces.
2. The camera response supplies its MAC, current IPv4 address, HTTP/RTSP ports, SoC, firmware version and explicit `activated` flag.
3. An explicit `activated: false` response is shown as **Not activated**. Discovery does not mark the camera Initialized.
4. Select the live camera and use **Initialize**. The app assesses supported capabilities and opens the validated same-host camera setup page in the in-app WebView. Initial password creation remains the camera firmware's own first-boot flow.
5. After setup, rediscover and refresh the camera. The app does not treat a WebView load as proof of activation.
6. For an authenticated ONVIF camera with verified stable identity and interface details, the mobile static IPv4 flow can validate conflicts, ask for confirmation, apply the change and read back the result. DHCP and DNS operations also use the ONVIF service.

## Network constraints

Contract B requires a usable IPv4 address to respond. DHCP or IPv4 link-local addressing is the expected initial path. If a camera has no IPv4 address at all, the current IP-based discovery packet cannot configure one by itself. Mobile does not silently change Android/iOS network settings.

Static IP configuration and first-time activation are separate operations. Static IP requires a reachable authenticated ONVIF device service, a verified interface token and sufficient camera permissions. Vendor-specific initial activation for CP PLUS, Prama and Hikvision remains unsupported until official API/SDK documentation and exact-model tests are available.

## Firmware compatibility

The matching firmware daemon change is in `SiddharthBairi935/camera-web-ui`: it adds a UDP/9988 responder that reports public device identity, current IPv4 address and activation state. It never broadcasts credentials, serial numbers or session data. Physical camera and mobile OS multicast testing remains required.
