#!/bin/sh

set -eu
. "$(dirname -- "$0")/common.sh"

require_command docker
[ -f "$ENV_FILE" ] || die "Missing .env"

if [ "${1:-}" != "--no-backup" ]; then
  "$STACK_DIR/scripts/backup.sh" --config
fi

compose config -q
compose pull
compose up -d --remove-orphans
wait_for_healthy gluetun 180
wait_for_healthy slskd 240
wait_for_healthy droppedneedle 300
"$STACK_DIR/scripts/verify-vpn.sh"
"$STACK_DIR/scripts/check-port-forwarding.sh"

note "Applied the immutable image pins currently recorded in .env."
note "For a version upgrade, review upstream release notes and replace both tag and digest first."
