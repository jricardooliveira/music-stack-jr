#!/bin/sh

set -eu
. "$(dirname -- "$0")/common.sh"

require_command docker
require_command tar
[ -f "$ENV_FILE" ] || die "Missing .env"

mode=${1:-config}
case "$mode" in
  config|--config) mode=config ;;
  full|--full) mode=full ;;
  *) die "Usage: $0 [--config|--full]" ;;
esac

backup_dir="$STACK_DIR/backups"
timestamp=$(date -u '+%Y%m%dT%H%M%SZ')
archive="$backup_dir/music-stack-$mode-$timestamp.tar.gz"
mkdir -p "$backup_dir"
chmod 700 "$backup_dir"

slskd_was_running=false
droppedneedle_was_running=false
# Fail before archiving if Docker is inaccessible; otherwise live databases
# could be copied without stopping their writers.
slskd_state=$(container_state slskd)
droppedneedle_state=$(container_state droppedneedle)
[ "$slskd_state" = running ] && slskd_was_running=true
[ "$droppedneedle_state" = running ] && droppedneedle_was_running=true

resume_apps() {
  $slskd_was_running && compose start slskd >/dev/null
  $droppedneedle_was_running && compose start droppedneedle >/dev/null
}
trap resume_apps EXIT INT TERM

$droppedneedle_was_running && compose stop -t 60 droppedneedle
$slskd_was_running && compose stop -t 60 slskd

if [ "$mode" = full ]; then
  tar -C "$STACK_DIR" -czf "$archive" \
    .env \
    data/gluetun \
    data/slskd \
    data/droppedneedle/config \
    data/droppedneedle/cache \
    data/droppedneedle/plugins \
    data/droppedneedle/imports \
    data/music \
    data/shared
else
  tar -C "$STACK_DIR" -czf "$archive" \
    .env \
    data/gluetun \
    data/slskd \
    data/droppedneedle/config \
    data/droppedneedle/cache \
    data/droppedneedle/plugins \
    data/droppedneedle/imports
fi

chmod 600 "$archive"
note "Backup created: $archive"
note "It contains .env secrets; encrypt it before copying it off-host."
