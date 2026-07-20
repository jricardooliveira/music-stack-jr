#!/bin/sh

set -eu
. "$(dirname -- "$0")/common.sh"

require_command docker
[ -f "$ENV_FILE" ] || die "Missing .env"

compose ps
note ""
for service in gluetun slskd droppedneedle; do
  note "$service: state=$(container_state "$service") health=$(container_health "$service")"
done

note ""
note "Published ports:"
id=$(container_id gluetun)
if [ -n "$id" ]; then
  docker port "$id"
else
  note "gluetun container is missing"
fi
