#!/bin/bash
set -euo pipefail
# shellcheck source=immich/control/backup.sh
source /opt/immich/backup.sh
header=/run/secrets/immich-header
report() {
  local error=''
  if [[ -e /state/alarm ]]; then error=check_run; fi
  if [[ -e /state/run ]]; then
    jq -c --arg error "$error" 'if $error!="" then .error=$error else . end' /state/run
  else
    jq -nc --arg error "$error" '{state:"idle",runId:null,started:null,paused:false,error:(if $error=="" then null else $error end)}'
  fi
}
reply() {
  local empty='{}'
  printf 'HTTP/1.1 %s\r\nConnection: close\r\nCache-Control: no-store\r\nContent-Type: application/json\r\n\r\n%s\n' "$1" "${2:-$empty}"
  exit 0
}
request() {
  local line method id='' auth=0 end=0 i action
  IFS= read -r -t 3 -n 512 method || exit 1
  for ((i=0; i<16; i++)); do
    IFS= read -r -t 3 -n 512 line || exit 1
    [[ $line == *$'\r' ]] || reply '400 Bad Request'
    case ${line%$'\r'} in
      '') end=1; break ;;
      Authorization:*)
        [[ $auth == 0 && ${#line} == 87 && ${line%$'\r'} == "$(<"$header")" ]] || reply '401 Unauthorized'
        auth=1 ;;
      X-Run-Id:*)
        [[ -z $id && ${line%$'\r'} =~ ^X-Run-Id:\ ([1-9][0-9]{0,18}-[0-9]{13})$ ]] || reply '400 Bad Request'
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
  bash /opt/immich/backup.sh "$action" "$id" </dev/null >/dev/null 2>&1 || reply '409 Conflict'
  reply '200 OK' "$(report)"
}
check_job() {
  local status age
  [[ ! -e /server/blocked && ! -e /ml/blocked ]] || return 1
  load || return 1
  case $phase in
    idle|failed|finished) [[ ! -e /gate/hold && ! -e /gate/server.request && ! -e /gate/ml.request ]]; return ;;
    blocked) return 1 ;;
    prepared) id=$previous; assert_pause || return 1 ;;
    acquiring|dumping|releasing) if flock -n /state/lock true; then return 1; fi ;;
    *) return 1 ;;
  esac
  age=$(( $(date +%s) - started ))
  status=$(immich_operations backrest | immich_status "$previous") || return 1
  if [[ $phase == prepared && $status == terminal ]]; then
    bash /opt/immich/backup.sh recover "$previous" </dev/null >/dev/null 2>&1 &
    return 0
  fi
  [[ $phase == releasing || $status == active ]] && (( age < 21600 ))
}
watchdog() {
  while :; do
    touch /tmp/heartbeat
    if [[ -e /gate/hold ]]; then touch /state/heartbeat; fi
    if check_job 2>/dev/null; then
      rm -f /state/alarm
    else
      [[ -e /state/alarm ]] || echo 'ALERT Immich: inspect backup and worker state immediately' >&2
      touch /state/alarm
    fi
    sleep 10
  done
}
if [[ ${1:-} == request ]]; then request; fi
address=$(getent ahostsv4 immich-control-only | awk 'NR==1{print $1}')
[[ -n $address && -r $header && -w /state && -w /gate && -w /dump ]]
if [[ ${1:-} == health ]]; then
  [[ ! -e /state/alarm && -f /tmp/heartbeat ]]
  (( $(date +%s) - $(stat -c %Y /tmp/heartbeat) < 60 ))
  curl -q -fsS --noproxy '*' -m 4 -H @"$header" "http://$address:8080/backup/status" | jq -e '.state!=null' >/dev/null
  if [[ ! -e /gate/hold ]]; then online && [[ $(sql 'SELECT 1') == 1 ]] || exit 1; fi
  exit 0
fi
watchdog &
socat "TCP4-LISTEN:8080,bind=$address,reuseaddr,fork,max-children=8" 'EXEC:bash /opt/immich/server.sh request' &
wait -n
exit 1
