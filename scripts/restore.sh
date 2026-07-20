#!/bin/sh

set -eu
. "$(dirname -- "$0")/common.sh"

require_command docker
require_command tar

archive=${1:-}
[ -n "$archive" ] || die "Usage: $0 /path/to/music-stack-backup.tar.gz"
[ -f "$archive" ] || die "Backup not found: $archive"

note "This stops the stack and overlays files from: $archive"
printf 'Type RESTORE to continue: '
read -r answer
[ "$answer" = RESTORE ] || die "Restore cancelled"

if [ -f "$ENV_FILE" ]; then
  compose stop -t 60 || true
fi

entries=$(tar -tzf "$archive")
[ -n "$entries" ] || die "Backup archive is empty"
if printf '%s\n' "$entries" | grep -Eq '(^/|(^|/)\.\.(/|$))'; then
  die "Backup contains an unsafe absolute or parent-relative path"
fi
tar -C "$STACK_DIR" -xzf "$archive"
chmod 600 "$ENV_FILE"
note "Restore complete. Run scripts/start.sh and then the verification scripts."
