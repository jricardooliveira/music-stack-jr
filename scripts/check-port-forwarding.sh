#!/bin/sh

set -eu
. "$(dirname -- "$0")/common.sh"

require_command docker

vpn_status=$(compose exec -T gluetun wget -q -O - http://127.0.0.1:8000/v1/vpn/status)
port_json=$(compose exec -T gluetun wget -q -O - http://127.0.0.1:8000/v1/portforward)
forwarded_port=$(printf '%s\n' "$port_json" | sed -n 's/.*"port"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p')

case "$vpn_status" in
  *'"status":"running"'*|*'"status": "running"'*) ;;
  *) die "VPN is not running: $vpn_status" ;;
esac
[ -n "$forwarded_port" ] || die "No current Proton forwarded port: $port_json"
[ "$forwarded_port" -ge 1 ] && [ "$forwarded_port" -le 65535 ] || die "Invalid forwarded port: $forwarded_port"

api_key=$(env_value SLSKD_API_KEY)
[ -n "$api_key" ] || die "SLSKD_API_KEY is missing"

if compose exec -T slskd wget -q -O - http://127.0.0.1:5030/api/v0/options >/dev/null 2>&1; then
  die "slskd options API unexpectedly accepted an unauthenticated request"
fi

options=$(compose exec -T -e CHECK_API_KEY="$api_key" slskd /bin/sh -c \
  'wget -q --header="X-API-Key: $CHECK_API_KEY" -O - http://127.0.0.1:5030/api/v0/options')
slskd_port=$(printf '%s\n' "$options" | sed -n 's/.*"listenPort"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p' | head -n 1)
[ -n "$slskd_port" ] || die "Could not read slskd listenPort from its authenticated API"
[ "$slskd_port" = "$forwarded_port" ] || die "Port mismatch: Proton=$forwarded_port slskd=$slskd_port"

port_hex=$(printf '%04X' "$forwarded_port")
if ! compose exec -T -e CHECK_PORT_HEX="$port_hex" gluetun /bin/sh -c \
  'awk -v suffix=":"$CHECK_PORT_HEX '\''$2 ~ suffix"$" && $4 == "0A" { found=1 } END { exit !found }'\'' /proc/net/tcp /proc/net/tcp6'; then
  die "slskd is not listening on forwarded port $forwarded_port"
fi

recent_errors=$(compose logs --no-color --since 10m gluetun 2>/dev/null | grep -Ei 'port forward.*(error|fail|expir)' || true)
if [ -n "$recent_errors" ]; then
  note "WARNING: recent Gluetun port-forwarding errors were found:"
  note "$recent_errors"
fi

note "Port forwarding verification passed"
note "Proton mapping:       $forwarded_port (TCP and UDP, renewed by Gluetun)"
note "slskd configured port: $slskd_port"
note "Kernel listener:      active"
note "slskd API auth:       enforced"
