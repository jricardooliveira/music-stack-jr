#!/bin/sh

set -eu

STACK_DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
COMPOSE_FILE="$STACK_DIR/compose.yaml"
ENV_FILE="$STACK_DIR/.env"

compose() {
  docker compose --project-directory "$STACK_DIR" --env-file "$ENV_FILE" -f "$COMPOSE_FILE" "$@"
}

die() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

note() {
  printf '%s\n' "$*"
}

require_command() {
  command -v "$1" >/dev/null 2>&1 || die "Required command not found: $1"
}

env_value() {
  key=$1
  awk -v wanted="$key" '
    index($0, wanted "=") == 1 {
      print substr($0, length(wanted) + 2)
      exit
    }
  ' "$ENV_FILE"
}

container_id() {
  compose ps -q "$1"
}

container_state() {
  id=$(container_id "$1") || return $?
  [ -n "$id" ] || {
    printf 'missing\n'
    return
  }
  docker inspect --format '{{.State.Status}}' "$id"
}

container_health() {
  id=$(container_id "$1") || return $?
  [ -n "$id" ] || {
    printf 'missing\n'
    return
  }
  docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$id"
}

wait_for_healthy() {
  service=$1
  timeout=${2:-180}
  started=$(date +%s)

  while :; do
    health=$(container_health "$service")
    case "$health" in
      healthy)
        note "$service is healthy"
        return 0
        ;;
      unhealthy|exited|dead|missing)
        compose logs --no-color --tail 80 "$service" >&2 || true
        die "$service entered state: $health"
        ;;
    esac

    now=$(date +%s)
    [ $((now - started)) -lt "$timeout" ] || {
      compose logs --no-color --tail 80 "$service" >&2 || true
      die "Timed out waiting for $service to become healthy"
    }
    sleep 2
  done
}
