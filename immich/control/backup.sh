#!/bin/bash
set -euo pipefail
umask 077
# shellcheck source=backup/hooks/immich-operations.sh
source /opt/immich/immich-operations.sh
# shellcheck source=immich/control/queues.sh
source /opt/immich/queues.sh
state=/state
gate=/gate
dump=/dump/immich.sql.gz
export PGHOST=database PGPORT=5432 PGDATABASE="$DB_DATABASE_NAME" PGUSER="$DB_USERNAME" PGCONNECT_TIMEOUT=5
sql() { PGPASSWORD=$DB_PASSWORD timeout 15 psql -XAtw -v ON_ERROR_STOP=1 -c "$1"; }

online() {
  curl -q -fsS --noproxy '*' -m 3 http://immich-server:2283/api/server/ping | jq -e '.res=="pong"' >/dev/null &&
    curl -q -fsS --noproxy '*' -m 3 http://immich-machine-learning:3003/ping >/dev/null && workers_ready
}
pending() { [[ $(immich_operations backrest | immich_run START) == "$id" ]]; }
owned() { [[ -s $1 && ! -L $1 && $(<"$1") == "$id" ]]; }

publish() {
  local tmp
  tmp=$(mktemp "${1%/*}/.new.XXXXXXXX") || return 1
  printf '%s\n' "$2" >"$tmp" && sync "$tmp" && mv -fT "$tmp" "$1" && sync "${1%/*}"
}
record() {
  local data
  data=$(jq -nc --arg id "$id" --arg phase "$1" --argjson started "$started" --arg digest "$digest" --arg error "${2:-}" '
    {state:$phase,runId:$id,started:$started,paused:($phase=="prepared"),digest:$digest,
     error:(if $error=="" then null else $error end)}') || return 1
  publish "$state/run" "$data"
}
load() {
  phase=idle previous='' started=0 digest=''
  if [[ -e $state/run ]]; then
    local row
    row=$(jq -er '[.state,.runId,.started,.digest]|@tsv' "$state/run")
    IFS=$'\t' read -r phase previous started digest <<<"$row"
  fi
}

no_clients() {
  [[ $(sql "SELECT count(*) FROM pg_stat_activity WHERE datname=current_database() AND pid<>pg_backend_pid() AND (backend_type='client backend' OR backend_type IS NULL)") == 0 ]]
}
supported() {
  # Do not silently backup an unmapped external library. 21:00 UTC is the
  # required independent native slot, set via Immich administration, not SQL.
  [[ $(sql "SELECT current_setting('server_version_num')::int/10000=14
    AND (SELECT extversion FROM pg_extension WHERE extname='vchord')='0.4.3'
    AND (SELECT extversion FROM pg_extension WHERE extname='vector')='0.8.1'
    AND NOT EXISTS (SELECT 1 FROM pg_extension WHERE extname='vectors')
    AND NOT EXISTS (SELECT 1 FROM library WHERE \"deletedAt\" IS NULL)
    AND NOT EXISTS (SELECT 1 FROM asset WHERE \"isExternal\" OR \"originalPath\" !~ '^/data/(upload|library|profile|encoded-video)/')
    AND NOT EXISTS (SELECT 1 FROM system_metadata WHERE key='maintenance-mode' AND value::jsonb->>'isMaintenanceMode'='true')
    AND EXISTS (SELECT 1 FROM system_metadata WHERE key='system-config' AND
      coalesce(value::jsonb#>>'{backup,database,enabled}','true')='true' AND
      value::jsonb#>>'{backup,database,cronExpression}' IN ('0 21 * * *','0 0 21 * * *'))") == t ]]
}
preflight() {
  [[ ! -e $gate/hold && ! -e $state/alarm && ! -L $dump && -w /dump && -w $state ]]
  storage_ok
  [[ $(date -u +%H) != 20 && $(date -u +%H) != 21 ]]
  local role size space
  for role in server ml; do
    [[ ! -e $gate/$role.request && ! -e /$role/drained && ! -e /$role/blocked && ! -e /$role/run ]]
    if flock -n "$gate/$role.lock" true; then return 1; fi
  done
  online
  native_idle /native
  supported
  size=$(sql 'SELECT pg_database_size(current_database())')
  space=$(df -Pk /dump | awk 'END {print $4}')
  [[ $size =~ ^[0-9]+$ && $space =~ ^[0-9]+$ ]]
  ((size>0 && space*1024 > 2*size + 1073741824))
}
storage_ok() {
  [[ -f $state/storage-ok && ! -L $state/storage-ok && $(stat -c %u "$state/storage-ok") == 0 ]] &&
    (( $(date +%s) - $(stat -c %Y "$state/storage-ok") < 125 ))
}

drain() {
  local role=$1 fd=$2
  publish "$gate/$role.request" "$id"
  until owned "/$role/drained"; do
    [[ ! -e /$role/blocked && ! -e /$role/refused && $SECONDS -lt 300 ]]
    pending
    sleep 1
  done
  flock -x -w 5 "$fd"
  owned "/$role/drained"
}
assert_pause() {
  owned "$gate/hold" && owned "$gate/server.request" && owned "$gate/ml.request" &&
    owned /server/drained && owned /ml/drained && [[ ! -e /server/blocked && ! -e /ml/blocked ]]
}
release() {
  local role deadline=$((SECONDS+270))
  owned "$gate/hold" || return 1
  for role in ml server; do
    if [[ -e $gate/$role.request ]]; then
      owned "$gate/$role.request" || return 1
      rm "$gate/$role.request" && sync "$gate" || return 1
    fi
    if [[ $role == ml ]]; then
      exec 6<&-
      until curl -q -fs --noproxy '*' -m 3 http://immich-machine-learning:3003/ping >/dev/null; do
        (( SECONDS < deadline )) || return 1
        sleep 2
      done
    else
      exec 7<&-
    fi
  done
  until online && [[ ! -e /server/run && ! -e /ml/run ]]; do
    (( SECONDS < deadline )) || return 1
    sleep 2
  done
  owned "$gate/hold" && rm "$gate/hold" && sync "$gate"
}
rollback() {
  trap - EXIT
  if [[ -n ${part:-} ]]; then rm -f "$part"; fi
  if release; then record failed prepare_failed; else record blocked recovery_required; fi
  exit 1
}

fresh_dump() {
  part=$(mktemp /dump/.immich.XXXXXXXX)
  PGPASSWORD=$DB_PASSWORD timeout 900 pg_dump -w --clean --if-exists --no-owner --no-privileges | gzip -1 >"$part"
  [[ -s $part ]]
  gzip -t "$part"
  gzip -dc "$part" | awk '/^-- PostgreSQL database dump$/{h=1} /^-- PostgreSQL database dump complete$/{f=1} /^COPY public.asset /{a=1} /^COPY public.album /{b=1} END{exit !(h && f && a && b)}'
  digest=$(sha256sum "$part" | cut -d' ' -f1)
  assert_pause
  storage_ok
  no_clients
  pending
  sync "$part"
  mv -fT "$part" "$dump"
  part=''
  sync /dump
}

prepare() {
  if [[ $previous == "$id" ]]; then
    [[ $phase == prepared && -s $dump && $(sha256sum "$dump" | cut -d' ' -f1) == "$digest" ]]
    assert_pause
    return
  fi
  [[ $phase == idle || $phase == failed || $phase == finished ]]
  preflight
  started=$(date +%s) digest=''
  record acquiring
  trap rollback EXIT
  publish "$gate/hold" "$id"
  exec 7<"$gate/server.lock" 6<"$gate/ml.lock"
  drain server 7
  drain ml 6
  assert_pause
  no_clients
  native_idle /native
  supported
  pending
  record dumping
  fresh_dump
  record prepared
  trap - EXIT
}
finish() {
  [[ $previous == "$id" ]]
  if [[ $phase == finished ]]; then return 0; fi
  [[ $phase == prepared ]]
  assert_pause
  record releasing
  if ! release; then record blocked recovery_required; return 1; fi
  record finished
}
if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  exec 9>"$state/lock"
  flock -n 9
  load
  id=$2
  case $1 in
    prepare) pending; prepare ;;
    finish) [[ $(immich_operations backrest | immich_run END) == "$id" ]]; finish ;;
    recover) [[ $(immich_operations backrest | immich_status "$id") == terminal ]]; finish ;;
    *) exit 64 ;;
  esac
fi
