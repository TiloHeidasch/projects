#!/bin/bash
set -eu
base=/mnt/user/appdata/immich/backup-control
last=/run/immich-backup-alert
now=$(date +%s)
reasons=()
[[ ! -e $base/state/alarm ]] || reasons+=('Helper-Alarm')
[[ ! -e $base/server/blocked ]] || reasons+=('Server-Worker blockiert')
[[ ! -e $base/ml/blocked ]] || reasons+=('ML-Worker blockiert')
run_id='unbekannt'
run_label='Lauf-ID'
if [[ -e $base/gate/hold ]]; then
  id=$(cat "$base/gate/hold" 2>/dev/null || :)
  [[ ! $id =~ ^[1-9][0-9]{0,18}-[0-9]{13}$ ]] || run_id=$id
  # Allow the watchdog time to publish its first heartbeat after hold appears.
  # This grace does not suppress unhealthy helpers or other alarms.
  hold_time=$(stat -c %Y "$base/gate/hold" 2>/dev/null || echo 0)
  heartbeat_time=$(stat -c %Y "$base/state/heartbeat" 2>/dev/null || echo 0)
  if (( hold_time <= 0 || now < hold_time || now - hold_time >= 30 )); then
    if [[ ! -e $base/state/heartbeat ]]; then
      reasons+=('Heartbeat fehlt')
    elif (( heartbeat_time <= 0 || now < heartbeat_time || now - heartbeat_time >= 60 )); then
      reasons+=('Heartbeat veraltet oder nicht lesbar')
    fi
  fi
  health=$(timeout 8 docker inspect -f '{{.State.Health.Status}}' immich-immich-backup-helper-1 2>/dev/null || :)
  [[ $health == healthy ]] || reasons+=("Helper nicht healthy (${health:-nicht erreichbar})")
else
  run_label='Letzte bekannte Lauf-ID'
  id=$(jq -r '.runId // empty' "$base/state/run" 2>/dev/null || :)
  [[ ! $id =~ ^[1-9][0-9]{0,18}-[0-9]{13}$ ]] || run_id=$id
fi
if (( ${#reasons[@]} == 0 )); then
  rm -f "$last"
  exit 0
fi
if [[ -e $last ]] && (( now - $(stat -c %Y "$last") < 900 )); then exit 0; fi
reason=$(IFS='; '; printf '%s' "${reasons[*]}")
detail="Ursache: $reason. $run_label: $run_id. Nicht automatisch entsperren."
logger -t immich-backup-watch "$detail" || :
/usr/local/emhttp/webGui/scripts/notify -e 'Immich Backup' -s 'Schreibpause oder Freigaben prüfen' \
  -d "$detail" -i alert
touch "$last"
