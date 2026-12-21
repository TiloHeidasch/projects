#!/bin/bash
# Called in a separate process under flock. No client-provided paths or commands.
set -euo pipefail
umask 077
state_dir=/state
dump_dir=/dump
gate=/gate
config=/var/www/html/config/config.php
export PGHOST=database PGUSER="$DB_USER" PGDATABASE="$DB_DATABASE" PGCONNECT_TIMEOUT=5

sql() { PGPASSWORD=$DB_PASSWORD psql -XAtw -v ON_ERROR_STOP=1 -c "$1"; }
occ() { timeout 30 php /var/www/html/occ "$@"; }
maintenance() { occ status --output=json | jq -er '.maintenance | tostring'; }
available() {
  local attempt
  for ((attempt=0; attempt<30; attempt++)); do
    if curl -q -fs --noproxy '*' --max-time 2 -H 'Host: localhost' http://nextcloud/status.php |
      jq -se 'length==1 and (.[0] | .installed and .maintenance == false and .needsDbUpgrade == false)' >/dev/null; then
      return 0
    fi
    sleep 1
  done
  return 1
}

lease_held() {
  local rc=0
  flock -n -E 75 "$gate/$1" true || rc=$?
  [[ $rc == 75 ]]
}

writers_supported() {
  [[ -w $gate && -r $gate/writers && -w $config && -w /var/www/html/data ]] &&
    lease_held web && lease_held cron
}

fingerprint() {
  # Include the exact modification time: a later off/on can restore identical bytes.
  { stat -c %y "$config" && sha256sum "$config"; } | sha256sum | cut -d' ' -f1
}

own_hold() {
  [[ -f $gate/hold && ! -L $gate/hold && $(<"$gate/hold") == "$id" ]]
}

start_pending() {
  local current
  current=$(operations backrest | run_id START) || return 1
  [[ $current == "$id" ]]
}

pause_and_drain() {
  local tmp rc deadline
  [[ ! -e $gate/hold && ! -L $gate/hold ]]
  tmp=$(mktemp "$gate/.intent.XXXXXXXX")
  touch "$state_dir/heartbeat"
  printf '%s\n' "$id" >"$tmp"
  sync "$tmp"
  mv -nT "$tmp" "$gate/hold"
  own_hold
  paused=true
  sync "$gate"
  save draining
  # A writer checks intent AFTER admission. Exclusive ownership proves every
  # previously admitted request, cron run and cooperating CLI job has left.
  exec 8<"$gate/writers"
  deadline=$((SECONDS + 1100))
  while :; do
    if flock -x -E 75 -w 5 8; then break; else rc=$?; fi
    [[ $rc == 75 && $SECONDS -lt $deadline ]]
    start_pending
  done
  start_pending
  own_hold
  writers_supported
  [[ $(sql "SELECT count(*) FROM pg_stat_activity WHERE datname=current_database() AND (backend_type='client backend' OR backend_type IS NULL) AND pid<>pg_backend_pid()") == 0 ]]
}

assert_pause() {
  own_hold && [[ $owned == true && $paused == true && -n $stamp && $(fingerprint) == "$stamp" ]]
}

resume_own_pause() {
  own_hold || return 1
  rm -- "$gate/hold" && sync "$gate" || return 1
  exec 8<&-
}

save() {
  local tmp
  tmp=$(mktemp "$state_dir/.run.XXXXXXXX") || return 1
  jq -nc --arg state "$1" --arg id "$id" --argjson started "$started" \
    --arg error "${2:-}" --argjson owned "$owned" --argjson paused "$paused" \
    --arg stamp "$stamp" '{state:$state,runId:$id,started:$started,owned:$owned,paused:$paused,stamp:$stamp,
      error:(if $error=="" then null else $error end)}' >"$tmp" &&
    sync "$tmp" && mv -f "$tmp" "$state_dir/run" && sync "$state_dir"
}

load_run() {
  phase=idle previous='' owned=false paused=false started=0 stamp=''
  if [[ -e $state_dir/run ]]; then
    local row
    row=$(jq -er 'select((.owned|type)=="boolean" and (.paused|type)=="boolean") |
      [.state,.runId,.owned,.paused,.started,.stamp]|@tsv' "$state_dir/run")
    IFS=$'\t' read -r phase previous owned paused started stamp <<<"$row"
  fi
}

release() {
  if [[ $owned == true ]]; then
    assert_pause || return 1
    [[ $(maintenance) == true ]] || return 1
    assert_pause || return 1
    occ maintenance:mode --off >/dev/null || return 1
    [[ $(maintenance) == false ]] || return 1
    owned=false stamp=''
    save releasing || return 1
  fi
  if [[ $paused == true ]]; then
    resume_own_pause || return 1
    paused=false
    save releasing || return 1
  fi
  available
}

rollback() {
  trap - EXIT
  if [[ -n ${part:-} ]]; then rm -f "$part"; fi
  if [[ ${uncertain:-false} == false ]] && release; then save failed prepare_failed; else save blocked recovery_required; fi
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
  assert_pause
  sync "$part"
  mv -f "$part" "$dump_dir/nextcloud.dump"
  part=''
  sync "$dump_dir"
}

prepare() {
  if [[ $previous == "$id" ]]; then
    [[ $phase == prepared && -s $dump_dir/nextcloud.dump ]]
    assert_pause
    return
  fi
  [[ $phase == idle || $phase == finished || $phase == failed ]]
  writers_supported
  [[ ! -e $gate/hold && $(maintenance) == false ]]
  preflight
  started=$(date +%s)
  save acquiring
  trap rollback EXIT
  pause_and_drain
  # Recheck under exclusion: an administrator could have won admission before us.
  [[ $(maintenance) == false ]]
  save enabling
  uncertain=true
  occ maintenance:mode --on >/dev/null
  [[ $(maintenance) == true ]]
  stamp=$(fingerprint)
  [[ -n $stamp ]]
  owned=true
  uncertain=false
  save dumping
  publish_dump
  start_pending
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

# Terminal results tied to the original run. Never infer completion from age.
confirmed_stop() {
  jq -e --arg run "$1" '
    [.operations[] | select(.planId=="nextcloud")] as $ops |
    [$ops[] | select(.operationBackup != null and (.id+"-"+.unixTimeStartMs)==$run and
      (.unixTimeEndMs|tonumber?) > 0)] | select(length==1) | .[0] as $op |
    ($op.status=="STATUS_USER_CANCELLED" or $op.status=="STATUS_SUCCESS" or $op.status=="STATUS_WARNING") or
    ($op.status=="STATUS_ERROR" and any($ops[];
      .operationRunHook.parentOp==$op.id and .flowId==$op.flowId and
      (.operationRunHook.name|contains("plan/nextcloud/hook/")) and
      ((.operationRunHook.condition=="CONDITION_SNAPSHOT_START" and .status=="STATUS_ERROR") or
       .operationRunHook.condition=="CONDITION_SNAPSHOT_END")))' >/dev/null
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
