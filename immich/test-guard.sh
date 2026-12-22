#!/bin/bash
# Standalone regression test; does not contact Docker or production services.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=08_backup_guard.sh
source "$repo/08_backup_guard.sh"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/immich-guard.XXXXXXXX")
trap 'rm -rf "$test_dir"' EXIT
mkdir -p "$test_dir/state" "$test_dir/gate"
touch "$test_dir/state/lock"

printf '%s\n' '{"state":"finished","paused":false}' >"$test_dir/state/run"
guard_immich_state "$test_dir"
if guard_state "$test_dir"; then echo 'Nextcloud accepted missing ownership' >&2; exit 1; fi

printf '%s\n' '{"state":"finished","owned":false,"paused":false}' >"$test_dir/state/run"
guard_state "$test_dir"
printf '%s\n' '{"state":"prepared","paused":true}' >"$test_dir/state/run"
if guard_immich_state "$test_dir"; then echo 'Immich accepted prepared state' >&2; exit 1; fi
printf '%s\n' '{"state":"finished","paused":false}' >"$test_dir/state/run"
touch "$test_dir/gate/hold"
if guard_immich_state "$test_dir"; then echo 'Immich accepted active hold' >&2; exit 1; fi
if (guard_immich_lock() { :; }; guard_immich "$test_dir"); then echo 'Deployment accepted active Immich hold' >&2; exit 1; fi
rm "$test_dir/gate/hold"
printf '%s\n' '{"state":"failed","paused":false}' >"$test_dir/state/run"
guard_immich_state "$test_dir"
touch "$test_dir/state/alarm"
if guard_immich_state "$test_dir"; then echo 'Immich accepted active alarm' >&2; exit 1; fi
if (guard_immich_lock() { :; }; guard_immich "$test_dir"); then echo 'Deployment accepted Immich alarm' >&2; exit 1; fi
rm "$test_dir/state/alarm"
printf '%s\n' '{invalid' >"$test_dir/state/run"
if guard_immich_state "$test_dir" 2>/dev/null; then echo 'Immich accepted invalid state' >&2; exit 1; fi
echo 'PASS: separate Nextcloud and Immich state formats fail closed'
