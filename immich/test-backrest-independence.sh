#!/bin/bash
# Configuration and command-selection tests only; does not start containers.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
cd "$repo"
config=(docker-compose --env-file backup/.env.example -f backup/compose.yaml -f backup/compose.override.yaml)
"${config[@]}" config --no-env-resolution --format json |
  jq -e '.services.backrest | (.networks | has("backup_control") and
    (has("immich_backup_control")|not)) and
    all(.volumes[]; .target!="/run/secrets/immich-header")' >/dev/null
"${config[@]}" -f backup/compose.immich.yaml config --no-env-resolution --format json |
  jq -e '.services.backrest | (.networks | has("backup_control") and has("immich_backup_control")) and
    any(.volumes[]; .target=="/run/secrets/immich-header" and .read_only and
      .source=="/mnt/user/appdata/immich/backup-control/authorization")' >/dev/null
app=(docker-compose --env-file immich/.env.example -f immich/compose.yaml -f immich/compose.override.yaml)
"${app[@]}" config --no-env-resolution --format json |
  jq -e '(.services|has("immich-backup-helper")|not) and
    (.networks|has("immich_backup_control")|not) and
    all(.services["immich-server"].volumes[]; .target!="/gate" and .target!="/ack")' >/dev/null
"${app[@]}" -f immich/compose.backup.yaml config --no-env-resolution --format json |
  jq -e '.services as $s | $s["immich-backup-helper"].user=="999:999" and
    any($s["immich-server"].volumes[]; .target=="/gate" and
      .source=="/mnt/user/appdata/immich/backup-control/gate") and
    any($s["immich-backup-helper"].volumes[]; .target=="/dump" and
      .source=="/mnt/user/immich-photo/backups/backrest")' >/dev/null
grep -Fq 'dump=/backup/immich-photo/backups/backrest/immich.sql.gz' backup/hooks/immich.sh

# shellcheck source=08_backup_guard.sh
source "$repo/08_backup_guard.sh"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/backrest-independence.XXXXXXXX")
trap 'rm -rf "$test_dir"' EXIT
docker() {
  printf '%s\n' "$*" >>"$test_dir/calls"
  if [[ " $* " == *' config '* ]]; then
    if [[ " $* " == *'/immich/compose.yaml'* ]]; then
      if [[ " $* " == *'compose.backup.yaml'* ]]; then
        fixture='{"services":{"immich-server":{"image":"local/immich-writer:v4.0.1","volumes":[
          {"type":"bind","source":"/mnt/user/immich-photo","target":"/data"},
          {"type":"bind","source":"/mnt/user/appdata/immich/server-cache","target":"/cache"},
          {"type":"bind","source":"/etc/localtime","target":"/etc/localtime","read_only":true},
          {"type":"bind","source":"/mnt/user/appdata/immich/backup-control/gate","target":"/gate","read_only":true},
          {"type":"bind","source":"/mnt/user/appdata/immich/backup-control/server","target":"/ack"}]},
          "immich-machine-learning":{"image":"local/immich-ml-writer:v4.0.1"},"immich-backup-helper":{"user":"999:999"}}}'
        if [[ ${extra_dump_mount:-false} == true ]]; then
          jq '.services["immich-server"].volumes += [{"type":"bind","source":"/mnt/user/immich-photo/backups/backrest","target":"/other"}]' <<<"$fixture"
        else
          printf '%s\n' "$fixture"
        fi
      else
        printf '%s\n' '{"services":{"immich-server":{},"immich-machine-learning":{}}}'
      fi
    else
      printf '%s\n' '{"services":{"backrest":{"volumes":[{"target":"/backup"}]}}}'
    fi
  fi
}
immich_ready=false
protected_build "$repo/backup" --force-recreate
if grep -q 'compose.immich.yaml' "$test_dir/calls"; then
  echo 'Missing Immich prerequisites still selected the Immich overlay' >&2
  exit 1
fi
: >"$test_dir/calls"
immich_ready=true
protected_build "$repo/backup" --force-recreate
grep -q 'compose.immich.yaml' "$test_dir/calls"
: >"$test_dir/calls"
immich_ready=false
protected_build "$repo/immich" --force-recreate
if grep -q 'compose.backup.yaml' "$test_dir/calls"; then
  echo 'Missing backup prerequisites still selected the Immich overlay' >&2
  exit 1
fi
: >"$test_dir/calls"
immich_ready=true
protected_build "$repo/immich" --force-recreate
grep -q 'compose.backup.yaml' "$test_dir/calls"
extra_dump_mount=true
if ! protected_build "$repo/immich" --force-recreate; then
  echo 'Allowed server access to the backup directory was rejected' >&2
  exit 1
fi
extra_dump_mount=false
immich_ready=false
lock_engine() { return 0; }
guard_state() { return 0; }
guard_immich() { echo 'Unexpected Immich state dependency' >&2; return 1; }
backrest_idle() { return 0; }
# shellcheck disable=SC2218
protected_up "$repo/backup" --force-recreate
grep -q ' up ' "$test_dir/calls"
protected_up() {
  printf '%s\n' "$immich_ready" >>"$test_dir/fallback"
  [[ $immich_ready == false ]]
}
immich_ready=true failed=0
protected_up_with_fallback "$repo/backup" --force-recreate
[[ $immich_ready == false && $failed == 1 && $(cat "$test_dir/fallback") == $'true\nfalse' ]]
: >"$test_dir/fallback"
immich_ready=true failed=0
protected_up_with_fallback "$repo/immich" --force-recreate
[[ $immich_ready == false && $failed == 1 && $(cat "$test_dir/fallback") == $'true\nfalse' ]]
echo 'PASS: Backrest and Immich base configurations do not require backup integration'
