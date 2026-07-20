#!/bin/sh

set -eu
. "$(dirname -- "$0")/common.sh"

require_command curl
require_command docker

for service in gluetun slskd droppedneedle; do
  [ "$(container_state "$service")" = running ] || die "$service is not running"
  [ "$(container_health "$service")" = healthy ] || die "$service is not healthy"
done

host_ip=$(curl -4fsS --max-time 15 https://api.ipify.org)
gluetun_ip=$(compose exec -T gluetun wget -q -T 15 -O - https://api.ipify.org)
slskd_ip=$(compose exec -T slskd wget -q -T 15 -O - https://api.ipify.org)
droppedneedle_ip=$(compose exec -T droppedneedle curl -4fsS --max-time 15 https://api.ipify.org)

[ -n "$host_ip" ] || die "Could not determine host public IP"
[ "$gluetun_ip" = "$slskd_ip" ] || die "slskd public IP differs from Gluetun"
[ "$gluetun_ip" = "$droppedneedle_ip" ] || die "DroppedNeedle public IP differs from Gluetun"
[ "$gluetun_ip" != "$host_ip" ] || die "VPN IP matches the host IP; refusing to pass"

vpn_status=$(compose exec -T gluetun wget -q -O - http://127.0.0.1:8000/v1/vpn/status)
forwarded=$(compose exec -T gluetun wget -q -O - http://127.0.0.1:8000/v1/portforward)
location=$(compose exec -T gluetun wget -q -T 15 -O - https://ipinfo.io/json 2>/dev/null || true)
server_line=$(compose logs --no-color --tail 300 gluetun 2>/dev/null | awk '/\[wireguard\].*[Cc]onnect|VPN server|server selection/{line=$0} END{print line}')

case "$vpn_status" in
  *'"status":"running"'*|*'"status": "running"'*) ;;
  *) die "Gluetun control server does not report a running VPN: $vpn_status" ;;
esac

slskd_host_port=$(env_value SLSKD_WEB_PORT)
slskd_binding=$(compose port gluetun 5030 2>/dev/null || true)
[ "$slskd_binding" = "127.0.0.1:$slskd_host_port" ] || {
  die "slskd must remain localhost-only (got: $slskd_binding)"
}

droppedneedle_host_port=$(env_value DROPPEDNEEDLE_WEB_PORT)
droppedneedle_bind_address=$(env_value DROPPEDNEEDLE_BIND_ADDRESS)
[ -n "$droppedneedle_bind_address" ] || droppedneedle_bind_address=127.0.0.1
droppedneedle_binding=$(compose port gluetun 8688 2>/dev/null || true)
[ "$droppedneedle_binding" = "$droppedneedle_bind_address:$droppedneedle_host_port" ] || {
  die "DroppedNeedle binding differs from .env (expected $droppedneedle_bind_address:$droppedneedle_host_port, got: $droppedneedle_binding)"
}

note "VPN verification passed"
note "Host public IP:       $host_ip"
note "Gluetun public IP:    $gluetun_ip"
note "slskd public IP:      $slskd_ip"
note "DroppedNeedle IP:     $droppedneedle_ip"
note "VPN status:           $vpn_status"
note "Forwarded port:       $forwarded"
note "Configured countries: $(env_value SERVER_COUNTRIES)"
[ -n "$location" ] && note "VPN geolocation:      $(printf '%s' "$location" | tr '\n' ' ')"
[ -n "$server_line" ] && note "Latest server log:    $server_line"
note "slskd binding:        $slskd_binding (localhost only)"
note "DroppedNeedle binding: $droppedneedle_binding"
