#!/bin/bash
# Called in a separate process under flock. No client-provided paths or commands.
set -euo pipefail
umask 077
state_dir=/state
dump_dir=/dump
export PGHOST=database PGUSER="$DB_USER" PGDATABASE="$DB_DATABASE" PGCONNECT_TIMEOUT=5

sql() { PGPASSWORD=$DB_PASSWORD psql -XAtw -v ON_ERROR_STOP=1 -c "$1"; }
occ() { timeout 30 php /var/www/html/occ "$@"; }
maintenance() { occ status --output=json | jq -er '.maintenance | tostring'; }
available() {
  [[ $(maintenance) == false ]] &&
    curl -q -fsS --noproxy '*' --max-time 8 http://nextcloud/status.php |
      jq -e '.installed and .maintenance == false and .needsDbUpgrade == false' >/dev/null
}

# mini has neither an Apache drain barrier nor a confirmed cron interlock.
# A future Git change must implement all three functions before activation.
writers_supported() { return 1; }
pause_and_drain() { return 1; }
resume_own_pause() { return 1; }

save() {
  local tmp
  tmp=$(mktemp "$state_dir/.run.XXXXXXXX") || return 1
  jq -nc --arg state "$1" --arg id "$id" --argjson started "$started" \
    --arg error "${2:-}" --argjson owned "$owned" --argjson paused "$paused" \
    '{state:$state,runId:$id,started:$started,owned:$owned,paused:$paused,
      error:(if $error=="" then null else $error end)}' >"$tmp" &&
    sync "$tmp" && mv -f "$tmp" "$state_dir/run" && sync "$state_dir"
}

load_run() {
  phase=idle previous='' owned=false paused=false started=0
  if [[ -e $state_dir/run ]]; then
    local row
    row=$(jq -er 'select((.owned|type)=="boolean" and (.paused|type)=="boolean") |
      [.state,.runId,.owned,.paused,.started]|@tsv' "$state_dir/run")
    IFS=$'\t' read -r phase previous owned paused started <<<"$row"
  fi
}

release() {
  if [[ $paused == true ]]; then
    resume_own_pause || return 1
    paused=false
    save releasing || return 1
  fi
  if [[ $owned == true ]]; then
    [[ $(maintenance) == true ]] || return 1
    occ maintenance:mode --off >/dev/null || return 1
    owned=false
  fi
  available
}

rollback() {
  trap - EXIT
  if [[ -n ${part:-} ]]; then rm -f "$part"; fi
  if release; then save failed prepare_failed; else save blocked recovery_required; fi
  exit 1
}

preflight() {
  [[ -w $state_dir && -w $dump_dir && ! -L $dump_dir/nextcloud.dump ]]
  local size free
  size=$(sql 'SELECT pg_database_size(current_database())')
  free=$(df -Pk "$dump_dir" | awk 'END{print $4}')
  # Free blocks already exclude the existing dump. Leave headroom for expansion.
  [[ $size =~ ^[0-9]+$ && $free =~ ^[0-9]+$ ]]
  (( size > 0 && free * 1024 > 2 * size + 1073741824 ))
}

publish_dump() {
  part=$(mktemp "$dump_dir/.nextcloud.XXXXXXXX")
  PGPASSWORD=$DB_PASSWORD timeout 600 pg_dump -w -Fc -f "$part"
  [[ -s $part ]]
  pg_restore --list "$part" >/dev/null
  [[ $(maintenance) == true ]]
  sync "$part"
  mv -f "$part" "$dump_dir/nextcloud.dump"
  part=''
  sync "$dump_dir"
}

prepare() {
  if [[ $previous == "$id" ]]; then
    [[ $phase == prepared && $owned == true && $paused == true &&
       -s $dump_dir/nextcloud.dump && $(maintenance) == true ]]
    return
  fi
  [[ $phase == idle || $phase == finished || $phase == failed ]]
  [[ $(maintenance) == false ]]
  writers_supported
  preflight
  started=$(date +%s)
  save acquiring
  # Interrupted ownership transitions stay blocked for operator inspection.
  occ maintenance:mode --on >/dev/null
  owned=true
  trap rollback EXIT
  save preparing
  [[ $(maintenance) == true ]]
  pause_and_drain
  paused=true
  save dumping
  publish_dump
  save prepared
  trap - EXIT
}

finish() {
  [[ $id == "$previous" ]]
  if [[ $phase == finished ]]; then return 0; fi
  [[ $phase == prepared && $owned == true && $paused == true ]]
  save releasing
  if ! release; then save blocked recovery_required; return 1; fi
  save finished
}

# Only a confirmed user cancellation or a rejected START proves there is no
# ongoing upload. System interruptions and unknown results need inspection.
confirmed_stop() {
  jq -e --arg run "$1" '
    [.operations[] | select(.planId=="nextcloud")] as $ops |
    [$ops[] | select(.operationBackup != null and (.id+"-"+.unixTimeStartMs)==$run and
      (.unixTimeEndMs|tonumber?) > 0)] | select(length==1) | .[0] as $op |
    $op.status=="STATUS_USER_CANCELLED" or
    ($op.status=="STATUS_ERROR" and any($ops[];
      .operationRunHook.parentOp==$op.id and .flowId==$op.flowId and
      .operationRunHook.condition=="CONDITION_SNAPSHOT_START" and
      (.operationRunHook.name|contains("plan/nextcloud/hook/")) and .status=="STATUS_ERROR"))' >/dev/null
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  # shellcheck source=backup/hooks/operations.sh
  source /opt/nc-hooks/operations.sh
  exec 9>"$state_dir/lock"
  flock -n 9 || exit 1
  load_run
  id=$2
  case $1 in
    prepare) event=START ;;
    finish) event=END ;;
    recover)
      operations backrest | confirmed_stop "$id"
      finish
      exit ;;
    *) exit 1 ;;
  esac
  current=$(operations backrest | run_id "$event")
  [[ $id == "$current" ]]
  "$1"
fi
