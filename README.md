# Private Soulseek music stack for macOS + Colima

## Summary

This project turns a Mac running Colima into a private music search, download,
organization, and streaming server for the Mac or a trusted home LAN. DroppedNeedle is the user-facing
application, slskd connects it to Soulseek, and Gluetun forces every application
connection through Proton VPN over WireGuard.

In practical terms, it provides one workflow:

```text
Search or request music in DroppedNeedle
        -> slskd searches and downloads through Soulseek
        -> DroppedNeedle processes the completed download
        -> the organized release is stored in ./data/music
        -> play it in the browser or an OpenSubsonic client
```

The stack deliberately contains only three services:

| Service | Responsibility |
| --- | --- |
| **DroppedNeedle** | Search, requests, library management, importing, browser playback, and OpenSubsonic streaming |
| **slskd** | Soulseek login, search, transfers, shares, and dynamic forwarded-port integration |
| **Gluetun** | Proton VPN WireGuard tunnel, DNS protection, firewall kill switch, health monitoring, and NAT-PMP port forwarding |

### What makes this deployment different

- **No route around the VPN.** DroppedNeedle and slskd have no independent
  Docker network. Both use Gluetun's network namespace, so stopping Gluetun
  removes their internet access instead of exposing the host connection.
- **Scoped inbound access.** slskd administration remains bound to `127.0.0.1`.
  DroppedNeedle defaults to `127.0.0.1` but can be explicitly published to a
  trusted LAN for browser and OpenSubsonic clients.
- **Automatic Proton port forwarding.** Gluetun obtains and renews the NAT-PMP
  mapping; slskd detects every new forwarded port and changes its listener.
- **One final library.** Downloads stay under this project, and DroppedNeedle
  imports organized music into `./data/music` without mounting arbitrary macOS
  folders.
- **Reproducible and maintainable.** Images use stable version tags plus
  immutable multi-architecture digests. Configuration, databases, downloads,
  and music are persistent and covered by backup and restore scripts.
- **Hardened application containers.** The applications run as non-root, drop
  all Linux capabilities, use read-only root filesystems, and cannot access the
  Docker socket, host PID namespace, or host devices.

### Access

After startup and DroppedNeedle's one-time setup:

| Interface | URL |
| --- | --- |
| DroppedNeedle | <http://127.0.0.1:8688> |
| DroppedNeedle from LAN | `http://<MAC_LAN_IP>:8688` when LAN mode is enabled |
| slskd administration | <http://127.0.0.1:5030> |
| OpenSubsonic base URL | `http://<MAC_LAN_IP>:8688/subsonic` from a LAN client |

This is a local personal deployment, not a public or multi-host service. It does
not include Lidarr, Radarr, Sonarr, SABnzbd, a BitTorrent client, Navidrome, or
Docker Desktop.

Use Soulseek only for material you have the legal right to obtain and share.

## Quick start

1. Confirm Colima and Docker are running.
2. Copy `.env.example` to `.env`, add the Proton WireGuard private key and
   Soulseek credentials, then generate the local application secrets.
3. Put at least one legally shareable file in `data/shared/` or `data/music/`.
4. Run `./scripts/start.sh`.
5. Open DroppedNeedle and complete its supported one-time UI configuration.
6. Run the VPN, port-forwarding, and isolation verification scripts.

```bash
cd ~/dev/homelab/music-stack
cp .env.example .env
chmod 600 .env
# Edit .env before continuing.
./scripts/start.sh
./scripts/verify-vpn.sh
./scripts/check-port-forwarding.sh
./scripts/verify-isolation.sh
```

The detailed instructions below explain each step, the security model, upgrades,
backups, recovery, and troubleshooting.

## Contents

- [Architecture and security model](#architecture-and-security-model)
- [Supported and tested versions](#supported-and-tested-versions)
- [Directory layout](#directory-layout)
- [Prerequisites](#prerequisites)
- [Proton VPN configuration](#1-proton-vpn-wireguard-configuration)
- [Secrets and Soulseek](#2-secrets-and-local-identity)
- [Starting the stack](#4-start)
- [DroppedNeedle setup](#5-droppedneedle-first-run-setup)
- [Verification](#verification)
- [Lifecycle and logs](#lifecycle)
- [Backups and restore](#backups-and-restore)
- [Updating safely](#updating-safely)
- [Troubleshooting](#troubleshooting)

## Supported and tested versions

The configuration was checked against current upstream documentation and release
metadata on 2026-07-20. Images are pinned by stable version and immutable
multi-architecture index digest:

| Project | Pin |
| --- | --- |
| Gluetun | `v3.41.1` |
| slskd | `0.26.0` |
| DroppedNeedle | `v2.12.0` |

DroppedNeedle and slskd stable releases were rechecked on 2026-09-06.
DroppedNeedle is pinned to `v2.12.0`; slskd `0.26.0` remains the latest stable
release, with its existing digest unchanged. DroppedNeedle now allows ten
minutes for startup catalog migration before health-check failures count.
Its first boot upgrades and validates a database copy, retaining an automatic
backup under `data/droppedneedle/cache/upgrade-backups`. Take a configuration
backup before changing pins so rollback also restores the matching database.

The digests contain native `linux/arm64` images for Apple Silicon, so no emulation
is required.

DroppedNeedle's current slskd guide requires `>=0.25.0` and was last explicitly
verified against `0.25.1`. This stack pins stable slskd `0.26.0`, whose tagged
release retains the required API and native Gluetun integration. Treat the first
end-to-end request after an upgrade as a compatibility gate. If an upstream
regression appears, restore the configuration backup and deliberately pin the
documented `0.25.1` release and its digest instead of using `latest`.

### Validation performed on this deployment

The stack has been exercised on Apple Silicon with Colima's Docker runtime. The
following checks passed on 2026-07-20:

- all three containers reached healthy state;
- Gluetun, slskd, and DroppedNeedle reported the same VPN public IP, different
  from the macOS host IP;
- stopping Gluetun blocked outbound access from both applications, with no host
  network fallback;
- Proton assigned a new NAT-PMP port after reconnect and slskd automatically
  adopted the new listener;
- slskd connected and authenticated to Soulseek;
- a search completed with peer results;
- slskd was reachable through localhost only, and DroppedNeedle's configured
  host binding returned a healthy response;
- DroppedNeedle exposed its OpenSubsonic endpoint and correctly reported it as
  disabled before first-run activation.

Downloading, importing, browser playback, and authenticated OpenSubsonic
streaming remain operator tests because they require the supported DroppedNeedle
first-run setup and media the operator is entitled to use.

## Architecture and security model

```text
Mac browser                         Trusted LAN client
  | 127.0.0.1:5030 and :8688          | <MAC_LAN_IP>:8688 (opt-in)
  +-------------------+----------------+
                      v
+---------------- shared network namespace ----------------+
| Gluetun firewall + DNS over TLS + WireGuard               |
|   |-- slskd HTTP API/UI and Soulseek client               |
|   `-- DroppedNeedle UI, library, streaming, OpenSubsonic   |
+------------------------------------------------------------+
        |
        | Proton VPN P2P server + NAT-PMP port mapping
        v
    Soulseek and internet services
```

- Only Gluetun has `CAP_NET_ADMIN` and `/dev/net/tun`.
- slskd and DroppedNeedle use `network_mode: service:gluetun`, drop every
  capability, set `no-new-privileges`, use a read-only root filesystem, and run
  as the numeric non-root macOS user/group configured in `.env`.
- The applications have no Docker socket, host PID/IPC mode, host devices, or
  host filesystem mounts beyond this project's data directories.
- Gluetun's firewall is the kill switch. If its process or tunnel is stopped,
  the shared namespace retains the firewall rules and both applications lose
  internet access. `scripts/verify-isolation.sh` proves this automatically.
- slskd is always published on host `127.0.0.1`. DroppedNeedle uses
  `DROPPEDNEEDLE_BIND_ADDRESS`, which defaults to `127.0.0.1`; setting it to
  `0.0.0.0` makes only DroppedNeedle available on the Mac's network interfaces.
  The application processes listen on wildcard addresses *inside the isolated
  namespace*, as required for Docker port forwarding. LAN publishing changes
  inbound reachability only; it does not give either application an alternate
  outbound route around Gluetun.
- The Gluetun control server is not published. A route-scoped configuration
  allows unauthenticated, read-only access to VPN status, public IP, and the
  forwarded port only from containers already inside the shared namespace. No
  mutation or settings route is available.
- slskd's DroppedNeedle API key is administrator-role because DroppedNeedle must
  start searches and downloads, but its CIDR is restricted to loopback in the
  shared namespace. Web UI authentication remains enabled.

## Directory layout

```text
music-stack/
├── compose.yaml
├── .env                    # generated secrets; ignored by Git
├── .env.example
├── .gitignore
├── README.md
├── scripts/
└── data/
    ├── gluetun/
    ├── slskd/
    ├── droppedneedle/
    │   ├── config/
    │   ├── cache/
    │   ├── plugins/
    │   └── imports/
    ├── downloads/
    │   ├── incomplete/
    │   └── complete/
    ├── music/
    └── shared/
```

All exposed macOS paths are below `./data`. `/Users`, the home directory, and
the filesystem root are never mounted.

## Prerequisites

- macOS with Colima using the Docker runtime
- Docker Compose v2
- A paid Proton VPN plan with port forwarding
- A Soulseek username and password
- `curl`, `openssl`, and standard macOS command-line tools

Check the host without changing Colima:

```bash
colima status
docker version
docker compose version
docker info
uname -m
```

This project does not start, reconfigure, resize, or upgrade Colima. If Colima is
stopped, start it according to your existing local policy before continuing.

## 1. Proton VPN WireGuard configuration

1. Sign in to Proton VPN and open Downloads -> WireGuard configuration.
2. Choose a paid P2P server/profile.
3. Enable **NAT-PMP (port forwarding)** when generating the profile.
4. Leave **Moderate NAT disabled**. Proton documents that Moderate NAT and port
   forwarding cannot be used together.
5. Download the profile and copy only its `PrivateKey` value into
   `WIREGUARD_PRIVATE_KEY` in `.env`.
6. Set `SERVER_COUNTRIES` to one or more countries available to your plan. Do
   not pin one hostname unless you accept the availability risk. Gluetun's
   `PORT_FORWARD_ONLY=on` selects a Proton port-forwarding/P2P server.

The private key identifies the Proton WireGuard profile; it is not the Proton
account password. Never commit or paste the complete profile into the project.

Official references:

- <https://github.com/qdm12/gluetun-wiki/blob/main/setup/providers/protonvpn.md>
- <https://github.com/qdm12/gluetun-wiki/blob/main/setup/advanced/vpn-port-forwarding.md>
- <https://protonvpn.com/support/port-forwarding-manual-setup>

## 2. Secrets and local identity

This installation already generated independent random slskd web, API, JWT, and
DroppedNeedle first-run passwords with `openssl rand`; they exist only in the
ignored `.env` file. Replace the remaining three placeholders:

```dotenv
WIREGUARD_PRIVATE_KEY=...
SLSKD_USERNAME=...
SLSKD_SOULSEEK_PASSWORD=...
```

For a new copy, create `.env` from `.env.example` and generate each local secret
independently:

```bash
openssl rand -hex 32
```

Confirm `PUID` and `PGID` match the macOS account that owns this directory:

```bash
id -u
id -g
```

Keep secret values to single-line hexadecimal strings. Protect `.env` with
mode `0600`; `scripts/start.sh` enforces this.

For optional trusted-LAN access to DroppedNeedle, set:

```dotenv
DROPPEDNEEDLE_BIND_ADDRESS=0.0.0.0
```

Leave the default `127.0.0.1` in place for Mac-only access. LAN mode uses plain
HTTP and should only be enabled on a trusted private network. Do not port-forward
port `8688` on the router or expose it to the internet.

## 3. Soulseek share

slskd shares `/music` and `/shared` read-only. Put at least one music file you
are permitted to share under `data/shared/` or `data/music/` before expecting
searches to work. Soulseek rejects leeching accounts that share no files.

Use only content you have the legal right to download and share. The operator is
responsible for complying with applicable law and Soulseek's rules.

## 4. Start

```bash
cd ~/dev/homelab/music-stack
./scripts/start.sh
```

`start.sh` validates placeholders and Compose, pulls the immutable images,
starts the services in health order, waits for health, verifies all three public
IPs, verifies the configured host bindings, and checks Proton/slskd port forwarding.
When LAN mode is enabled, it also verifies DroppedNeedle through the Mac's active
LAN address.

Open:

- DroppedNeedle: <http://127.0.0.1:8688>
- DroppedNeedle from LAN: `http://<MAC_LAN_IP>:8688`
- slskd: <http://127.0.0.1:5030>

The slskd web username and password are in `.env`.

## 5. DroppedNeedle first-run setup

DroppedNeedle deliberately stores almost all configuration in its database and
supports first-run configuration through the UI. Its official configuration
documentation does not provide supported environment variables for pre-seeding
the admin account, library, download client, local playback, or Connect Apps.
Those values are therefore not injected through undocumented database writes or
invented environment variables.

Use these supported UI steps:

1. Create the admin account using `DROPPEDNEEDLE_ADMIN_USERNAME` and
   `DROPPEDNEEDLE_ADMIN_PASSWORD` from `.env`.
2. Settings -> Library: add `/music` and enable the desired scheduled scan.
3. Settings -> Download Client: enable slskd and enter:
   - URL: `http://127.0.0.1:5030`
   - API key: `SLSKD_API_KEY` from `.env`
4. Confirm the downloads mount reports **set, exists, writable, same
   filesystem**. Its path is `/slskd-downloads`.
5. Settings -> Local Files: configure `/music` for browser playback.
6. Settings -> Connect Apps: enable OpenSubsonic and create a separate,
   revocable app-password for each client. Use the server URL
   `http://127.0.0.1:8688/subsonic` on the Mac or
   `http://<MAC_LAN_IP>:8688/subsonic` on a trusted LAN client.
7. Settings -> Library: run the initial scan.

slskd writes completed downloads to `/downloads`, which is the same host
directory DroppedNeedle sees as `/slskd-downloads`. DroppedNeedle observes the
task, verifies/tags it, moves it to `/music`, and adds it to its library. No
manual import or external media server is required. The incomplete and complete
directories, and the final library, all live below the same `./data` filesystem.

Official references:

- <https://droppedneedle.com/docs/getting-started>
- <https://droppedneedle.com/docs/slskd-setup>
- <https://droppedneedle.com/docs/configuration>
- <https://github.com/slskd/slskd/blob/0.26.0/docs/config.md>

## Verification

Run the infrastructure checks after first start and after upgrades:

```bash
./scripts/status.sh
./scripts/verify-vpn.sh
./scripts/check-port-forwarding.sh
./scripts/verify-isolation.sh
./scripts/verify-lan.sh       # only when LAN mode is enabled
```

`verify-vpn.sh` executes an IP lookup separately from Gluetun, slskd, and
DroppedNeedle, requires all three VPN IPs to match, requires the VPN IP to differ
from the macOS host IP, reports health, country/geolocation, recent server log,
and forwarded port. It requires slskd to remain on `127.0.0.1` and checks that
DroppedNeedle exactly matches `DROPPEDNEEDLE_BIND_ADDRESS`.

`verify-lan.sh` resolves the Mac's active LAN IPv4 address, requires DroppedNeedle
to be published for LAN access, calls its health endpoint through that address,
and independently confirms that slskd is still localhost-only. The Mac-side test
cannot detect Wi-Fi access-point client isolation, so complete the last check from
the phone itself.

`verify-isolation.sh` stops only Gluetun, proves both still-running application
containers cannot reach the internet, restarts Gluetun, waits for health, then
restarts the applications in the recovered shared network namespace and proves
that both recover through the same VPN IP. A trap performs the same safe
recovery sequence if the test is interrupted or fails.

`check-port-forwarding.sh` compares Gluetun's current Proton mapping with
slskd's current dynamic `listenPort`, verifies a kernel listener exists, proves
the slskd options API rejects unauthenticated access, and warns about recent
port-forwarding errors. Proton leases are short-lived and renewed by Gluetun;
the control API exposes the active mapping, not a lease-expiry timestamp. A
missing mapping is therefore treated as expired/unavailable and fails the test.

### End-to-end application validation

Search terms, remote peers, desired releases, audio files, and per-user
OpenSubsonic app-passwords are not safe to fabricate. After completing the UI
setup, validate the application layer with content you are entitled to use:

1. Confirm slskd shows the Soulseek account as connected and its listen port as
   forwarded.
2. Search DroppedNeedle for a lawful test release and confirm results appear.
3. Request one release and observe `searching -> downloading -> processing ->
   completed`.
4. Confirm the completed source leaves `data/downloads/complete/` and appears
   under `data/music/`.
5. Confirm the album and artist appear in DroppedNeedle and play a track in the
   browser.
6. Connect an OpenSubsonic client using its app-password, browse the library,
   call the client's connection test/ping, and stream the same track.
7. Restart the containers with `docker compose restart`; confirm users, library,
   task history, slskd state, and music remain.
8. Run all three verification scripts again and inspect logs for errors.

This separates deterministic infrastructure tests from user-specific P2P and
media tests and avoids downloading arbitrary copyrighted material.

## Lifecycle

```bash
./scripts/start.sh
./scripts/status.sh
./scripts/stop.sh
```

`stop.sh` stops containers without deleting them. Bind-mounted configuration,
databases, downloads, and music survive container replacement and Colima
restarts.

## Logs

All services use Docker's `local` logging driver with rotation (10 MiB x 5 files
by default). slskd also writes persistent application logs below
`data/slskd/logs/`, with its own retention policy. DroppedNeedle and Gluetun log
to stdout/stderr by upstream design; their rotated Docker logs persist across
container restarts but are managed inside the Colima VM rather than included in
configuration backups.

```bash
docker compose logs -f --tail 200
docker compose logs -f gluetun
docker compose logs -f slskd
docker compose logs -f droppedneedle
```

Never enable Gluetun firewall debug logging during normal use. Avoid posting
startup logs publicly without first checking them for account or network data.

## Backups and restore

A configuration backup briefly stops the applications for database consistency
while leaving the VPN container running:

```bash
./scripts/backup.sh --config
```

A full backup additionally includes `data/music` and `data/shared`:

```bash
./scripts/backup.sh --full
```

Transient incomplete/completed downloads are excluded. DroppedNeedle's cache
directory is included because it contains the live library database and upgrade
backups. Archives are mode `0600` under `backups/` and contain `.env`; they
must be encrypted before off-host storage.

Restore overlays a validated archive after explicit confirmation:

```bash
./scripts/restore.sh backups/music-stack-config-YYYYMMDDTHHMMSSZ.tar.gz
./scripts/start.sh
```

Run every verification script after restore.

## Updating safely

`update.sh` creates a configuration backup, pulls the immutable references in
`.env`, recreates as needed, and reruns VPN and forwarding checks:

```bash
./scripts/update.sh
```

Immutable references never move automatically. For an actual version upgrade:

1. Read the release notes and migration documentation for all affected projects.
2. Confirm the release provides `linux/arm64`.
3. Obtain the new multi-architecture index digest:

   ```bash
   docker buildx imagetools inspect IMAGE:TAG
   ```

4. Replace both tag and digest in `.env`, never just one.
5. Run `./scripts/update.sh`.
6. Check migrations, logs, health, isolation, port forwarding, playback, and
   OpenSubsonic.

Do not switch these pins to `latest`; DroppedNeedle and slskd can introduce
database or configuration changes, and the digest is what makes a rollback
reproducible.

## Troubleshooting

### Colima or Docker is unreachable

Run `colima status` and `docker context show`. This stack expects the existing
Colima Docker context and does not repair Colima. The coding-agent sandbox may
be unable to open `~/.colima/default/docker.sock` even when your host shell can;
trust the result from your host terminal.

### Gluetun is unhealthy

Check `docker compose logs gluetun`. Common causes are an expired/wrong
WireGuard key, a country filter with no eligible server, or a profile generated
without NAT-PMP. Change the country filter before changing security controls.
Never turn off the firewall as a workaround.

### No forwarded port

Confirm the Proton plan is paid, the profile was generated with NAT-PMP, Moderate
NAT is off, and Gluetun has `PORT_FORWARD_ONLY=on` and
`VPN_PORT_FORWARDING=on`. Then restart Gluetun and run
`scripts/check-port-forwarding.sh`.

### slskd does not connect or searches are empty

Check the Soulseek credentials and place a shareable file under `data/shared`.
Review `data/slskd/logs` and the slskd UI. The VPN integration intentionally
delays Soulseek login until Gluetun is healthy and provides a forwarded port.

### DroppedNeedle reports a degraded download mount

Confirm `/slskd-downloads` is configured in DroppedNeedle, `/downloads` in
slskd, and `/music` as the library. Do not replace these with unrelated host
paths. On macOS, keep the whole project in a location Colima already mounts.

### Permission denied

Confirm `PUID`/`PGID` equal `id -u`/`id -g`, stop the stack, and restore ownership
of this project's `data` directories to that macOS user. Do not solve permission
errors by running the applications as root or using mode `0777`.

### DroppedNeedle does not open from another LAN device

Run `scripts/verify-lan.sh`. If the Mac-side LAN health check passes but the phone
still cannot connect, confirm both devices are on the same non-guest Wi-Fi, turn
off client/AP isolation, and allow incoming connections for Colima in the macOS
Firewall. Confirm the phone URL uses the Mac's current LAN IP and port `8688`.
Never expose slskd port `5030` or forward either port on the internet router.

## Optional MusicBrainz Picard

Picard is intentionally not included: the core project must contain exactly the
three requested services, and DroppedNeedle already performs fingerprinting,
tagging, and organization. If Picard is evaluated later, add it in a separate
optional Compose override, keep it off the internet unless required, mount only
an explicit staging/library path, and do not place it in the critical import
path until metadata behavior and rollback are tested.
