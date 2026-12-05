#!/bin/sh

set -eu
. "$(dirname -- "$0")/common.sh"

#require_command colima
require_command docker
require_command openssl
[ -f "$ENV_FILE" ] || die "Missing .env; copy .env.example and fill it in"

if grep -q '=REPLACE_' "$ENV_FILE"; then
  grep '=REPLACE_' "$ENV_FILE" >&2
  die "Replace every required value shown above in .env before starting"
fi

#colima status >/dev/null 2>&1 || die "Colima is not running. Start it yourself with: colima start"
docker info >/dev/null 2>&1 || die "Docker cannot reach the daemon"

umask 077
mkdir -p \
  "$STACK_DIR/data/gluetun/auth" \
  "$STACK_DIR/data/slskd" \
  "$STACK_DIR/data/droppedneedle/config" \
  "$STACK_DIR/data/droppedneedle/cache" \
  "$STACK_DIR/data/droppedneedle/plugins" \
  "$STACK_DIR/data/droppedneedle/imports" \
  "$STACK_DIR/data/downloads/incomplete" \
  "$STACK_DIR/data/downloads/complete" \
  "$STACK_DIR/data/music" \
  "$STACK_DIR/data/shared"

chmod 600 "$ENV_FILE"
chmod 700 "$STACK_DIR/data/gluetun" "$STACK_DIR/data/slskd" "$STACK_DIR/data/droppedneedle/config"
chmod 750 "$STACK_DIR/data/downloads" "$STACK_DIR/data/music" "$STACK_DIR/data/shared"

compose config -q
compose pull
compose up -d --remove-orphans

wait_for_healthy gluetun 180
wait_for_healthy slskd 240
wait_for_healthy droppedneedle 600
wait_for_healthy navidrome 300
if compose config --services | grep -qx twingate; then
  wait_for_healthy twingate 120
fi

"$STACK_DIR/scripts/verify-vpn.sh"
"$STACK_DIR/scripts/check-port-forwarding.sh"

droppedneedle_bind_address=$(env_value DROPPEDNEEDLE_BIND_ADDRESS)
[ -n "$droppedneedle_bind_address" ] || droppedneedle_bind_address=127.0.0.1
if [ "$droppedneedle_bind_address" != 127.0.0.1 ]; then
  "$STACK_DIR/scripts/verify-lan.sh"
fi

note ""
note "Stack started."
note "DroppedNeedle: http://127.0.0.1:$(env_value DROPPEDNEEDLE_WEB_PORT)"
note "slskd:         http://127.0.0.1:$(env_value SLSKD_WEB_PORT)"
note "Complete DroppedNeedle's supported first-run UI setup as documented in README.md."
