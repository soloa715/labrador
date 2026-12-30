# Ten more built-in screens (1.1)

Sources and checks behind each screen. "Live" means Labrador's own code ran against the real app; the others follow the published schema or source and have not been run against a real system.

| App | Checked against | Sign-in | Shows | Can do | Checked |
| --- | --- | --- | --- | --- | --- |
| Scryer | 0.24.0 | API key (Bearer) | Queue, missing, titles with subtitles, activity | Pause, resume, get the best release | Live; the queue was empty, so its rows and buttons weren't |
| Pterodactyl | Panel 2.0.0, Wings; 1.15.3 source | Client API key (Bearer) | Servers with CPU and memory, console | Start, stop, restart, commands | Live on 2.0.0 |
| Proxmox Backup Server | 4.2.0 | API token | Datastores, last backups, failed jobs | Nothing | Live |
| Unraid | API 4.37.19 schema | API key | Array, disks, parity check, containers, VMs, unread alerts | Start, stop and restart containers and VMs | Docs only |
| Beszel | 0.22.0 | API key (Bearer) | CPU, memory, disk, uptime, temperature and alerts per system | Nothing | Live; no alert went off |
| Komodo | 2.4.0 | Key and secret | Servers, stacks, deployments, recent updates, logs | Start, stop, restart, redeploy | Live; stacks weren't acted on |
| OPNsense | 27.1 development source | Key and secret (Basic) | Gateways with delay and loss, services, firmware | Restart a service | Docs only |
| Synology DSM | py-synologydsm-api | Account, with a one-time code if it uses one | Volumes, disk health and temperature | Nothing | Docs only |
| UniFi Network | 10.6.109 | API key | Devices with load, access points, clients | Restart a device | Address, health and refused key live; the rest docs only |
| Tailscale | Go client 2.13.0 | OAuth client | Devices, last seen, key expiry | Nothing | Docs only |

Sources: [Scryer](https://github.com/scryer-media/scryer), [Pterodactyl](https://github.com/pterodactyl/panel) and [Wings](https://github.com/pterodactyl/wings), [Proxmox Backup Server](https://github.com/proxmox/proxmox-backup), [Unraid API](https://github.com/unraid/api), [Beszel](https://github.com/henrygd/beszel), [Komodo](https://github.com/moghtech/komodo), [OPNsense](https://github.com/opnsense/core), [py-synologydsm-api](https://github.com/mib1185/py-synologydsm-api), [UniFi Network API reference](https://github.com/gigabrit/unifi-network-api-reference), [Tailscale's Go client](https://github.com/tailscale/tailscale-client-go-v2).

## Worth knowing

- **Pterodactyl's console.** Panel 2 has an address for the latest lines. Panel 1 only gives them out over the WebSocket its web page uses, straight from the node, so there the device must reach the node, and a console through a Labrador server needs panel 2. The panel keeps a server's state for up to 20 seconds, so a start or stop shows with a delay.
- **Unraid's array can't be started or stopped** from Labrador.
- **Synology.** Storage isn't part of Synology's official API documents; Home Assistant's library reads the same address. DSM blocks addresses after repeated wrong passwords, so Labrador doesn't repeat a refused sign-in for half an hour. The device token from a one-time code stays in the device's keychain. A shared lab needs an account without 2-step sign-in.
- **Tailscale** is added by hand with the address `https://api.tailscale.com`; a scan can't find it.
- **Live tests:** `tools/contract/up_servers.py` starts Scryer, Beszel, Komodo and Proxmox Backup Server for `app/test/contract/servers_contract_test.dart`.
