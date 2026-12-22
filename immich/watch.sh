#!/bin/bash
set -eu
base=/mnt/user/immich-db-backup/.control
last=/run/immich-backup-alert
if timeout 20 bash "$(dirname "$0")/storage.sh" >/dev/null 2>&1; then
  touch "$base/state/storage-ok"
  if [[ ! -e $base/state/alarm && ! -e $base/server/blocked && ! -e $base/ml/blocked ]] &&
     { [[ ! -e $base/gate/hold ]] || { [[ -e $base/state/heartbeat ]] &&
       (( $(date +%s) - $(stat -c %Y "$base/state/heartbeat") < 60 )) &&
       [[ $(timeout 8 docker inspect -f '{{.State.Health.Status}}' immich-immich-backup-helper-1) == healthy ]]; }; }; then
    rm -f "$last"
    exit 0
  fi
else
  rm -f "$base/state/storage-ok"
fi
if [[ -e $last ]] && (( $(date +%s) - $(stat -c %Y "$last") < 900 )); then exit 0; fi
/usr/local/emhttp/webGui/scripts/notify -e 'Immich Backup' -s 'Schreibpause oder Freigaben prüfen' \
  -d 'Backrest-Operation, Worker und Share-Exporte kontrollieren; nicht automatisch entsperren.' -i alert
touch "$last"
