#!/bin/bash
# Linux-only flock regression; no Docker socket or production paths.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=08_backup_guard.sh
source "${IMMICH_TEST_GUARD_FILE:-$repo/08_backup_guard.sh}"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
for integration in nc immich; do
  mkdir -p "$work/$integration/state" "$work/$integration/gate"
  touch "$work/$integration/state/lock"
done
printf '%s\n' '{"state":"prepared","owned":true,"paused":true}' >"$work/nc/state/run"
printf '%s\n' '{"state":"prepared","paused":true}' >"$work/immich/state/run"
if (guard_helper "$work/nc"); then echo 'Active Nextcloud accepted' >&2; exit 1; fi
if (guard_immich "$work/immich"); then echo 'Active Immich accepted' >&2; exit 1; fi
printf '%s\n' '{"state":"finished","owned":false,"paused":false}' >"$work/nc/state/run"
printf '%s\n' '{"state":"finished","paused":false}' >"$work/immich/state/run"
(
  guard_helper "$work/nc"
  guard_immich "$work/immich"
  if flock -n "$work/nc/state/lock" true; then echo 'Nextcloud lock not held' >&2; exit 1; fi
  if flock -n "$work/immich/state/lock" true; then echo 'Immich lock not held' >&2; exit 1; fi
)
(guard_helper "$work/nc")
(guard_immich "$work/immich")
echo 'PASS: both active states denied, both finished states unlock normally'
