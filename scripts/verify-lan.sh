#!/bin/sh

set -eu
. "$(dirname -- "$0")/common.sh"

require_command curl
require_command docker
require_command ipconfig
require_command route

bind_address=$(env_value DROPPEDNEEDLE_BIND_ADDRESS)
[ -n "$bind_address" ] || bind_address=127.0.0.1
[ "$bind_address" != 127.0.0.1 ] || {
  die "DroppedNeedle is configured for Mac-only access; set DROPPEDNEEDLE_BIND_ADDRESS=0.0.0.0 to enable LAN access"
}

host_port=$(env_value DROPPEDNEEDLE_WEB_PORT)
[ -n "$host_port" ] || host_port=8688

slskd_host_port=$(env_value SLSKD_WEB_PORT)
[ -n "$slskd_host_port" ] || slskd_host_port=5030
slskd_binding=$(compose port gluetun 5030 2>/dev/null || true)
[ "$slskd_binding" = "127.0.0.1:$slskd_host_port" ] || {
  die "slskd is not localhost-only (got: $slskd_binding)"
}

droppedneedle_binding=$(compose port gluetun 8688 2>/dev/null || true)
[ "$droppedneedle_binding" = "$bind_address:$host_port" ] || {
  die "DroppedNeedle is not published on $bind_address:$host_port (got: $droppedneedle_binding)"
}

active_interface=$(route -n get default 2>/dev/null | awk '/interface:/{print $2; exit}')
[ -n "$active_interface" ] || die "Could not determine the active macOS network interface"
lan_ip=$(ipconfig getifaddr "$active_interface" 2>/dev/null || true)
[ -n "$lan_ip" ] || die "Could not determine the IPv4 address for $active_interface"
[ "$lan_ip" != 127.0.0.1 ] || die "Active interface resolved to loopback"

health=$(curl --noproxy '*' -fsS --max-time 10 "http://$lan_ip:$host_port/health")
case "$health" in
  *'"status":"ok"'*|*Healthy*) ;;
  *) die "Unexpected DroppedNeedle LAN health response: $health" ;;
esac

note "LAN verification passed"
note "DroppedNeedle:  http://$lan_ip:$host_port"
note "OpenSubsonic:   http://$lan_ip:$host_port/subsonic"
note "slskd remains:  $slskd_binding"
note "A phone can still be blocked by macOS Firewall or Wi-Fi client isolation; confirm from the phone itself."
