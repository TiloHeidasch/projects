#!/bin/bash
set -eu
base=/mnt/user/appdata/immich/backup-control
last=/run/immich-backup-alert
if [[ ! -e $base/state/alarm && ! -e $base/server/blocked && ! -e $base/ml/blocked ]] &&
   { [[ ! -e $base/gate/hold ]] || { [[ -e $base/state/heartbeat ]] &&
     (( $(date +%s) - $(stat -c %Y "$base/state/heartbeat") < 60 )) &&
     [[ $(timeout 8 docker inspect -f '{{.State.Health.Status}}' immich-immich-backup-helper-1) == healthy ]]; }; }; then
  rm -f "$last"
  exit 0
fi
if [[ -e $last ]] && (( $(date +%s) - $(stat -c %Y "$last") < 900 )); then exit 0; fi
/usr/local/emhttp/webGui/scripts/notify -e 'Immich Backup' -s 'Schreibpause oder Freigaben prüfen' \
  -d 'Backrest-Operation und Worker kontrollieren; nicht automatisch entsperren.' -i alert
touch "$last"
