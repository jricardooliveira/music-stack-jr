#!/bin/sh

set -eu
. "$(dirname -- "$0")/common.sh"

require_command docker

for service in gluetun slskd droppedneedle; do
  [ "$(container_state "$service")" = running ] || die "$service must be running before this test"
done

recovered=false
recover() {
  if ! $recovered; then
    note "Restarting Gluetun..."
    compose start gluetun >/dev/null
    wait_for_healthy gluetun 180
    note "Restarting applications in the recovered VPN network namespace..."
    compose restart slskd droppedneedle >/dev/null
    wait_for_healthy slskd 180
    wait_for_healthy droppedneedle 180
    recovered=true
  fi
}
trap recover EXIT INT TERM

note "Stopping Gluetun while leaving both application containers running..."
compose stop -t 20 gluetun
sleep 3

if compose exec -T slskd wget -q -T 8 -O - https://api.ipify.org >/dev/null 2>&1; then
  die "Isolation failure: slskd reached the internet with Gluetun stopped"
fi
note "slskd internet access is blocked"

if compose exec -T droppedneedle curl -4fsS --max-time 8 https://api.ipify.org >/dev/null 2>&1; then
  die "Isolation failure: DroppedNeedle reached the internet with Gluetun stopped"
fi
note "DroppedNeedle internet access is blocked"

recover
trap - EXIT INT TERM

recovery_started=$(date +%s)
slskd_ip=
droppedneedle_ip=
while :; do
  slskd_ip=$(compose exec -T slskd wget -q -T 8 -O - https://api.ipify.org 2>/dev/null || true)
  droppedneedle_ip=$(compose exec -T droppedneedle curl -4fsS --max-time 8 https://api.ipify.org 2>/dev/null || true)

  if [ -n "$slskd_ip" ] && [ "$slskd_ip" = "$droppedneedle_ip" ]; then
    break
  fi

  recovery_now=$(date +%s)
  [ $((recovery_now - recovery_started)) -lt 90 ] || {
    die "Applications did not recover matching VPN connectivity within 90 seconds"
  }
  sleep 2
done

note "Isolation verification passed; both applications recovered through $slskd_ip"
