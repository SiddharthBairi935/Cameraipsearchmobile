# Safe different-subnet recovery

This is a dry-run recovery planner, not an automatic host-network configurator.

- It never changes host IP, DHCP, gateway, DNS or routes.
- It requires an explicit camera IPv4 address and prefix; it does not guess a subnet from open ports.
- It excludes the camera, current host and caller-reserved addresses from its temporary host-IP suggestion.
- The suggestion is not proof of vacancy. The user must independently verify it is unused before manually applying it.
- It retains the original host address, prefix, gateway and DHCP/static mode for restoration.
- After temporary connectivity, rediscovery and stable MAC/serial identity must be revalidated before any camera write.
- The original host configuration must be restored and connectivity checked before closing recovery.

A lack of ping response is not proof that an address is unused. UI confirmation, OS-specific settings launchers, automated restoration and physical-camera qualification remain separate integration work. No host network settings are modified by this code.
