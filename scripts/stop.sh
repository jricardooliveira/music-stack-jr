#!/bin/sh

set -eu
. "$(dirname -- "$0")/common.sh"

require_command docker
[ -f "$ENV_FILE" ] || die "Missing .env"
compose stop -t 30
