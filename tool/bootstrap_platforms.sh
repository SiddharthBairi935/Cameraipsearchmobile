#!/usr/bin/env bash
set -euo pipefail

if ! command -v flutter >/dev/null 2>&1; then
  echo "Flutter SDK is required. Install Flutter and retry." >&2
  exit 1
fi

tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT
flutter create --platforms=android,ios --project-name camera_ip_search_mobile --org com.oxita "$tmp_dir/camera_ip_search_mobile"
cp -R "$tmp_dir/camera_ip_search_mobile/android" .
cp -R "$tmp_dir/camera_ip_search_mobile/ios" .

# Native Android permission bridge for Android 17+ (API 37).
kotlin_dir="android/app/src/main/kotlin/com/oxita/camera_ip_search_mobile"
mkdir -p "$kotlin_dir"
cat > "$kotlin_dir/MainActivity.kt" <<'KOTLIN'
package com.oxita.camera_ip_search_mobile

import android.content.Context
import android.content.pm.PackageManager
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import java.net.NetworkInterface
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var permissionResult: MethodChannel.Result? = null
    private var multicastLock: WifiManager.MulticastLock? = null
    private val permissionRequestCode = 9107
    private val localNetworkPermission = "android.permission.ACCESS_LOCAL_NETWORK"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.oxita.camera_ip_search_mobile/local_network"
        ).setMethodCallHandler { call, result ->
            if (call.method == "getNetworkInterfaceDetails") {
                val requested = call.argument<String>("interfaceName").orEmpty()
                try {
                    val networkInterface = NetworkInterface.getByName(requested)
                    if (networkInterface == null) {
                        result.success(mapOf("available" to false, "name" to requested))
                    } else {
                        val ipv4Addresses = networkInterface.interfaceAddresses.mapNotNull { entry ->
                            val address = entry.address as? java.net.Inet4Address ?: return@mapNotNull null
                            val prefix = entry.networkPrefixLength.toInt()
                            if (prefix !in 1..32) return@mapNotNull null
                            mapOf(
                                "address" to address.hostAddress,
                                "prefixLength" to prefix,
                                "broadcast" to (entry.broadcast as? java.net.Inet4Address)?.hostAddress.orEmpty()
                            )
                        }
                        // Read the OS routing table without changing routes or adapter settings.
                        // A missing route is reported as unavailable, never guessed from the IP.
                        val connectivity = getSystemService(Context.CONNECTIVITY_SERVICE) as android.net.ConnectivityManager
                        val matchingLink = connectivity.allNetworks.asSequence()
                            .mapNotNull { network -> connectivity.getLinkProperties(network) }
                            .firstOrNull { it.interfaceName == networkInterface.name }
                        val routes = matchingLink?.routes.orEmpty().map { route ->
                            mapOf(
                                "destination" to route.destination.toString(),
                                "gateway" to route.gateway?.hostAddress.orEmpty(),
                                "isDefault" to route.isDefaultRoute
                            )
                        }
                        val defaultGateway = matchingLink?.routes
                            ?.firstOrNull { it.isDefaultRoute && it.gateway is java.net.Inet4Address }
                            ?.gateway?.hostAddress.orEmpty()
                        val dnsServers = matchingLink?.dnsServers.orEmpty()
                            .filterIsInstance<java.net.Inet4Address>()
                            .map { it.hostAddress.orEmpty() }
                        result.success(mapOf(
                            "available" to true,
                            "name" to networkInterface.name,
                            "mtu" to runCatching { networkInterface.mtu }.getOrNull(),
                            "isUp" to runCatching { networkInterface.isUp }.getOrDefault(false),
                            "isLoopback" to runCatching { networkInterface.isLoopback }.getOrDefault(false),
                            "addresses" to ipv4Addresses,
                            "routes" to routes,
                            "defaultGateway" to defaultGateway,
                            "dnsServers" to dnsServers,
                            "routeDetailsAvailable" to (matchingLink != null),
                            "dhcpState" to "unknown"
                        ))
                    }
                } catch (error: Exception) {
                    result.error("interface_diagnostics_failed", error.message ?: "Unable to inspect interface.", null)
                }
                return@setMethodCallHandler
            }
            if (call.method == "probeIpv4Conflict") {
                val targetText = call.argument<String>("address").orEmpty()
                val interfaceName = call.argument<String>("interfaceName").orEmpty()
                // Interface-scoped reachability is only positive occupancy evidence.
                // A timeout is never reported as Clear: Android's public app APIs
                // do not expose a validated ARP duplicate-address-detection socket.
                Thread {
                    val outcome: Map<String, String> = try {
                        val octets = targetText.split(".").map { it.toIntOrNull() }
                        if (octets.size != 4 || octets.any { it == null || it < 0 || it > 255 }) {
                            mapOf("state" to "unknown", "evidence" to "A valid IPv4 address is required.")
                        } else {
                            val targetBytes = octets.map { it!!.toByte() }.toByteArray()
                            val target = java.net.InetAddress.getByAddress(targetBytes) as java.net.Inet4Address
                            val networkInterface = NetworkInterface.getByName(interfaceName)
                            if (networkInterface == null || !networkInterface.isUp) {
                                mapOf("state" to "unknown", "evidence" to "The selected interface is unavailable or not running.")
                            } else {
                                var attachedSubnet = false
                                var reservedTarget = false
                                for (entry in networkInterface.interfaceAddresses) {
                                    val local = entry.address as? java.net.Inet4Address ?: continue
                                    val prefix = entry.networkPrefixLength.toInt()
                                    if (prefix !in 1..32) continue
                                    if (target.address.contentEquals(local.address)) {
                                        reservedTarget = true
                                        break
                                    }
                                    val mask = if (prefix == 32) -1 else (-1 shl (32 - prefix))
                                    val targetValue = java.nio.ByteBuffer.wrap(target.address).int
                                    val localValue = java.nio.ByteBuffer.wrap(local.address).int
                                    if ((targetValue and mask) != (localValue and mask)) continue
                                    attachedSubnet = true
                                    if (prefix in 1..30) {
                                        val network = localValue and mask
                                        val broadcast = network or mask.inv()
                                        if (targetValue == network || targetValue == broadcast) {
                                            reservedTarget = true
                                            break
                                        }
                                    }
                                }
                                when {
                                    reservedTarget -> mapOf("state" to "unknown", "evidence" to "Target is the interface address, subnet network or broadcast address.")
                                    !attachedSubnet -> mapOf("state" to "unknown", "evidence" to "Target is not on a subnet attached to the selected interface.")
                                    target.isReachable(networkInterface, 1, 1200) ->
                                        mapOf("state" to "conflict", "evidence" to "An interface-scoped ICMP reachability response was received. Treat the target as occupied; this is not an ARP DAD result.")
                                    else -> mapOf("state" to "unknown", "evidence" to "No ICMP response. This does not prove the address is free; assignment remains blocked.")
                                }
                            }
                        }
                    } catch (error: Exception) {
                        mapOf("state" to "unknown", "evidence" to "Android reachability probe failed: ${error.message ?: "unknown error"}")
                    }
                    Handler(Looper.getMainLooper()).post { result.success(outcome) }
                }.start()
                return@setMethodCallHandler
            }
            if (call.method == "acquireMulticastLock") {
                val wifiManager = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
                if (multicastLock == null) {
                    multicastLock = wifiManager.createMulticastLock("camera_ip_search_mobile_discovery").apply {
                        setReferenceCounted(false)
                    }
                }
                if (multicastLock?.isHeld != true) multicastLock?.acquire()
                result.success(true)
                return@setMethodCallHandler
            }
            if (call.method == "releaseMulticastLock") {
                if (multicastLock?.isHeld == true) multicastLock?.release()
                result.success(true)
                return@setMethodCallHandler
            }
            if (call.method != "requestLocalNetworkPermission") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            if (Build.VERSION.SDK_INT < 37 || applicationInfo.targetSdkVersion < 37 ||
                checkSelfPermission(localNetworkPermission) == PackageManager.PERMISSION_GRANTED
            ) {
                result.success(true)
                return@setMethodCallHandler
            }
            if (permissionResult != null) {
                result.error("permission_in_progress", "A local-network permission request is already active.", null)
                return@setMethodCallHandler
            }
            permissionResult = result
            requestPermissions(arrayOf(localNetworkPermission), permissionRequestCode)
        }
    }

    override fun onDestroy() {
        if (multicastLock?.isHeld == true) multicastLock?.release()
        super.onDestroy()
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != permissionRequestCode) return
        val granted = grantResults.isNotEmpty() &&
            grantResults[0] == PackageManager.PERMISSION_GRANTED
        permissionResult?.success(granted)
        permissionResult = null
    }
}
KOTLIN

python3 - <<'PY'
from pathlib import Path

# file_picker's Android lifecycle dependency requires compileSdk 36+.
# Flutter templates vary between Groovy/Kotlin DSL and SDK releases, so
# normalize the generated compileSdk declaration rather than matching one
# template spelling. Fail loudly if the template changes unexpectedly.
import re
import os

compile_sdk_updated = False
for gradle_file in [Path("android/app/build.gradle.kts"), Path("android/app/build.gradle")]:
    if gradle_file.exists():
        gradle_content = gradle_file.read_text()
        gradle_content, replacements = re.subn(
            r"(?m)^(\s*)compileSdk(?:Version)?\s*(?:=\s*)?(?:flutter\.compileSdkVersion|\d+)(\s*(?://.*)?)$",
            r"\g<1>compileSdk = 36\g<2>",
            gradle_content,
        )
        if replacements:
            compile_sdk_updated = True
            gradle_file.write_text(gradle_content)
            print(f"Set {gradle_file} compileSdk to 36.")
if not compile_sdk_updated:
    raise SystemExit("Could not find a generated Android compileSdk declaration to raise to 36.")

# Some Flutter plugins ship Android library modules pinned to API 34.
# The app-level compileSdk alone does not override those library modules.
pub_cache = Path(os.environ.get("PUB_CACHE", str(Path.home() / ".pub-cache")))
for gradle_file in pub_cache.glob("hosted/pub.dev/*/android/build.gradle*"):
    content = gradle_file.read_text()
    updated = re.sub(
        r"(?m)^(\s*)compileSdkVersion\s+(?:flutter\.compileSdkVersion|\d+)",
        r"\g<1>compileSdkVersion 36",
        content,
    )
    updated = re.sub(
        r"(?m)^(\s*)compileSdk\s*=\s*(?:flutter\.compileSdkVersion|\d+)",
        r"\g<1>compileSdk = 36",
        updated,
    )
    # Groovy Android library plugins may use the positional form: compileSdk 34.
    # The app-level SDK does not override a plugin module's own declaration.
    updated = re.sub(
        r"(?m)^(\s*)compileSdk\s+(?:flutter\.compileSdkVersion|\d+)(\s*(?://.*)?)$",
        r"\g<1>compileSdk 36\g<2>",
        updated,
    )
    if updated != content:
        gradle_file.write_text(updated)
        print(f"Raised Android plugin compileSdk to 36: {gradle_file.parent.parent.name}")

manifest = Path("android/app/src/main/AndroidManifest.xml")
if manifest.exists():
    content = manifest.read_text()
    content = re.sub(r'android:label="[^"]+"', 'android:label="Oxita Camera IP Search"', content, count=1)
    # Many IP cameras expose their first-time setup UI over plain HTTP.
    # Android 9+ blocks cleartext WebView loads unless explicitly allowed.
    # The in-app WebView restricts top-level navigation to the selected camera
    # host and prompts before accepting that camera's self-signed TLS cert.
    # The plugin does not expose a cross-platform subresource request allowlist.
    # This cleartext setting is app-wide, not restricted to camera IPs.
    if "android:usesCleartextTraffic" not in content:
        content = content.replace(
            "<application",
            '<application android:usesCleartextTraffic="true"',
            1,
        )
    permissions = [
        "android.permission.INTERNET",
        "android.permission.ACCESS_NETWORK_STATE",
        "android.permission.ACCESS_WIFI_STATE",
        "android.permission.CHANGE_WIFI_MULTICAST_STATE",
        "android.permission.ACCESS_LOCAL_NETWORK",
    ]
    additions = "".join(
        f'    <uses-permission android:name="{permission}" />\n'
        for permission in permissions
        if f'android:name="{permission}"' not in content
    )
    if additions:
        content = content.replace("<application", additions + "    <application", 1)
        manifest.write_text(content)

plist = Path("ios/Runner/Info.plist")
if plist.exists():
    content = plist.read_text()
    # Permit local-network camera HTTP pages in WKWebView without relaxing
    # transport security for ordinary remote web content.
    if "<key>NSAppTransportSecurity</key>" not in content:
        ats = """<key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsLocalNetworking</key>
        <true/>
    </dict>
"""
        content = content.replace("</dict>", ats + "</dict>", 1)
    display_key = "<key>CFBundleDisplayName</key>"
    if display_key in content:
        content = re.sub(r"(<key>CFBundleDisplayName</key>\s*<string>)[^<]*(</string>)", r"\1Oxita Camera IP Search\2", content, count=1)
    else:
        content = content.replace("</dict>", display_key + "\n    <string>Oxita Camera IP Search</string>\n</dict>", 1)
    key = "<key>NSLocalNetworkUsageDescription</key>"
    if key not in content:
        entry = key + "\n    <string>Discover and configure compatible cameras on your local network.</string>\n"
        content = content.replace("</dict>", entry + "</dict>", 1)
    plist.write_text(content)

# Request the iOS multicast entitlement used by ONVIF WS-Discovery and SSDP.
# Apple must approve this capability and the provisioning profile must include it.
entitlements = Path("ios/Runner/Runner.entitlements")
if entitlements.parent.exists():
    entitlements.write_text("""<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.developer.networking.multicast</key>
    <true/>
</dict>
</plist>
""")
    project = Path("ios/Runner.xcodeproj/project.pbxproj")
    if project.exists():
        project_content = project.read_text()
        bundle_id = "PRODUCT_BUNDLE_IDENTIFIER = com.oxita.cameraIpSearchMobile;"
        if "CODE_SIGN_ENTITLEMENTS = Runner/Runner.entitlements;" not in project_content:
            project_content = project_content.replace(
                bundle_id,
                bundle_id + "\\n\\t\\t\\t\\tCODE_SIGN_ENTITLEMENTS = Runner/Runner.entitlements;"
            )
        project.write_text(project_content)
app_delegate = Path("ios/Runner/AppDelegate.swift")
if app_delegate.exists():
    content = app_delegate.read_text()
    if "getNetworkInterfaceDetails" not in content:
        content = content.replace("import UIKit", "import UIKit\nimport Darwin")
        marker = "    GeneratedPluginRegistrant.register(with: self)"
        handler = '''
    GeneratedPluginRegistrant.register(with: self)
    if let controller = window?.rootViewController as? FlutterViewController {
      let channel = FlutterMethodChannel(
        name: "com.oxita.camera_ip_search_mobile/local_network",
        binaryMessenger: controller.binaryMessenger
      )
      channel.setMethodCallHandler { call, result in
        guard call.method == "getNetworkInterfaceDetails" else {
          result(FlutterMethodNotImplemented)
          return
        }
        guard let arguments = call.arguments as? [String: Any],
              let requestedName = arguments["interfaceName"] as? String else {
          result(FlutterError(code: "invalid_arguments", message: "interfaceName is required.", details: nil))
          return
        }
        var addresses: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addresses) == 0, let first = addresses else {
          result(FlutterError(code: "interface_diagnostics_failed", message: "getifaddrs failed.", details: nil))
          return
        }
        defer { freeifaddrs(addresses) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        var found = false
        var isUp = false
        var isLoopback = false
        var ipv4Addresses: [[String: Any]] = []
        while let current = cursor {
          let item = current.pointee
          if let interfaceName = item.ifa_name,
             String(cString: interfaceName) == requestedName {
            found = true
            isUp = (item.ifa_flags & UInt32(IFF_UP)) != 0
            isLoopback = (item.ifa_flags & UInt32(IFF_LOOPBACK)) != 0
            if let addressPointer = item.ifa_addr,
               Int32(addressPointer.pointee.sa_family) == AF_INET,
               let maskPointer = item.ifa_netmask {
              let address = addressPointer.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
              let mask = maskPointer.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
              var addressValue = address.s_addr
              var maskValue = mask.s_addr
              var addressBuffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
              var maskBuffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
              let addressText = withUnsafePointer(to: &addressValue) {
                inet_ntop(AF_INET, $0, &addressBuffer, socklen_t(INET_ADDRSTRLEN))
              }.map { String(cString: $0) } ?? ""
              _ = withUnsafePointer(to: &maskValue) {
                inet_ntop(AF_INET, $0, &maskBuffer, socklen_t(INET_ADDRSTRLEN))
              }
              let maskHostOrder = UInt32(bigEndian: mask.s_addr)
              var prefix = 0
              var zeroSeen = false
              var contiguous = true
              for bit in stride(from: 31, through: 0, by: -1) {
                let isSet = (maskHostOrder & (UInt32(1) << bit)) != 0
                if isSet {
                  if zeroSeen { contiguous = false; break }
                  prefix += 1
                } else {
                  zeroSeen = true
                }
              }
              if !addressText.isEmpty && contiguous && prefix > 0 && prefix <= 32 {
                ipv4Addresses.append(["address": addressText, "prefixLength": prefix])
              }
            }
          }
          cursor = item.ifa_next
        }
        result([
          "available": found,
          "name": requestedName,
          "isUp": isUp,
          "isLoopback": isLoopback,
          "mtu": NSNull(),
          "mtuAvailable": false,
          "addresses": ipv4Addresses,
          // Public iOS APIs do not expose reliable per-interface route,
          // gateway, DHCP or DNS state to this app. Keep these explicit
          // Unknown/Unavailable values rather than inferring from addresses.
          "routes": [],
          "defaultGateway": "",
          "dnsServers": [],
          "routeDetailsAvailable": false,
          "dhcpState": "unknown"
        ])
      }
    }
'''
        if marker in content:
            content = content.replace(marker, handler, 1)
            app_delegate.write_text(content)

PY

echo "Generated Android and iOS platform runners and local-network permission bridge."
echo "Android API 37+ requests ACCESS_LOCAL_NETWORK at runtime."
echo "iOS UDP multicast/broadcast still requires Apple's approved multicast entitlement and provisioning profile."
