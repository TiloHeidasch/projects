#!/bin/bash
set -euo pipefail
umask 077
if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  # shellcheck source=nextcloud/helper/backup.sh
  source /opt/helper/backup.sh
  # shellcheck source=backup/hooks/operations.sh
  source /opt/nc-hooks/operations.sh
fi
header=/run/secrets/nc-header

report() {
  local mode=null error='writer_barrier_unverified'
  if writers_supported; then error=''; fi
  if [[ -e $gate/hold ]]; then
    # Apache is intentionally offline. Do not run occ (or write a log) during restic.
    load_run
    id=$previous
    if assert_pause; then mode=true; fi
  else
    mode=$(curl -q -fs --noproxy '*' --max-time 3 -H 'Host: localhost' http://nextcloud/status.php |
      jq -r '.maintenance | select(type == "boolean")') || mode=null
  fi
  if [[ $mode != true && $mode != false ]]; then mode=null; error=app_unknown; fi
  if [[ -f /state/alarm && -e $gate/hold ]]; then error=check_run; fi
  if [[ -e /state/run ]]; then
    jq -c --argjson mode "$mode" --arg error "$error" '
      {state,runId,started,maintenance:$mode,error:(.error // (if $error=="" then null else $error end))}' /state/run
  else
    jq -nc --argjson mode "$mode" --arg error "$error" '
      {state:"idle",runId:null,started:null,maintenance:$mode,error:(if $error=="" then null else $error end)}'
  fi
}

reply() {
  local body='{}'
  printf 'HTTP/1.1 %s\r\nConnection: close\r\nCache-Control: no-store\r\nContent-Type: application/json\r\n\r\n%s\n' "$1" "${2:-$body}"
  exit 0
}

request() {
  local line method id='' auth=0 end=0 i
  IFS= read -r -t 3 -n 512 method || exit 1
  for ((i=0; i<16; i++)); do
    IFS= read -r -t 3 -n 512 line || exit 1
    [[ $line == *$'\r' ]] || reply '400 Bad Request'
    line=${line%$'\r'}
    case $line in
      '') end=1; break ;;
      Authorization:*)
        [[ $auth == 0 && $line == "$(<"$header")" && ${#line} == 86 ]] || reply '401 Unauthorized'
        auth=1 ;;
      X-Run-Id:*)
        [[ -z $id && $line =~ ^X-Run-Id:\ ([1-9][0-9]{0,18}-[0-9]{13})$ ]] || reply '400 Bad Request'
        id=${BASH_REMATCH[1]} ;;
    esac
  done
  [[ $auth == 1 && $end == 1 ]] || reply '401 Unauthorized'
  case ${method%$'\r'} in
    'GET /backup/status HTTP/1.1') reply '200 OK' "$(report)" ;;
    'POST /backup/prepare HTTP/1.1') action=prepare ;;
    'POST /backup/finish HTTP/1.1') action=finish ;;
    *) reply '404 Not Found' ;;
  esac
  [[ -n $id ]] || reply '400 Bad Request'
  # The worker must outlive loss of the socket; never send subprocess output.
  bash /opt/helper/backup.sh "$action" "$id" </dev/null >/dev/null 2>&1 || reply '409 Conflict'
  reply '200 OK' "$(report)"
}

check_job() {
  local row run phase since ops
  [[ -e /state/run ]] || { [[ ! -e $gate/hold ]]; return; }
  row=$(jq -er '[.runId,.state,.started]|@tsv' /state/run) || return 1
  IFS=$'\t' read -r run phase since <<<"$row"
  case $phase in
    finished|failed) [[ ! -e $gate/hold ]]; return ;;
    blocked) return 1 ;;
    prepared) (load_run && id=$previous && assert_pause) || return 1 ;;
    *) (( $(date +%s) - since < 2100 )) || return 1
       if flock -n /state/lock true; then return 1; fi ;;
  esac
  if [[ $run =~ ^acceptance-[0-9]+$ && $phase != prepared ]]; then
    (( $(date +%s) - since < 240 ))
    return
  fi
  ops=$(operations backrest) || return 1
  if [[ $phase == prepared ]] && confirmed_stop "$run" <<<"$ops"; then
    bash /opt/helper/backup.sh recover "$run" >/dev/null 2>&1
    return
  fi
  (( $(date +%s) - since < 21600 )) || return 1
  jq -e --arg run "$run" '
    [.operations[] | select(.operationBackup != null and .planId=="nextcloud" and
      (.id+"-"+.unixTimeStartMs)==$run and .status=="STATUS_INPROGRESS" and .unixTimeEndMs==null)] | length==1' <<<"$ops" >/dev/null
}

watchdog() {
  while :; do
    touch /tmp/heartbeat
    if [[ -e $gate/hold ]]; then touch /state/heartbeat; fi
    if check_job 2>/dev/null; then
      rm -f /state/alarm
    else
      [[ -e /state/alarm ]] || echo 'ALERT nextcloud backup: unresolved job, inspect maintenance immediately' >&2
      touch /state/alarm
    fi
    sleep 10
  done
}

main() {
  if [[ ${1:-} == request ]]; then request; fi
  address=$(getent ahostsv4 nc-control-only | awk 'NR==1 {print $1}')
  [[ -n $address && -r $header && -w /state && -w /dump ]]
  if [[ ${1:-} == health ]]; then
    [[ ! -e /state/alarm ]]
    [[ -f /tmp/heartbeat ]] && (( $(date +%s) - $(stat -c %Y /tmp/heartbeat) < 60 )) || exit 1
    curl -q -fsS --noproxy '*' --max-time 5 -H @"$header" "http://$address:8080/backup/status" |
      jq -se 'length==1 and (.[0] | .maintenance != null or
        (.state=="draining" or .state=="enabling" or .state=="releasing"))' >/dev/null
    if [[ -e $gate/hold ]]; then exit 0; fi
    [[ $(sql 'SELECT 1') == 1 ]]
    exit
  fi
  watchdog &
  socat "TCP4-LISTEN:8080,bind=$address,reuseaddr,fork,max-children=8" 'EXEC:bash /opt/helper/server.sh request' &
  wait -n
  exit 1
}
if [[ ${BASH_SOURCE[0]} == "$0" ]]; then main "$@"; fi
