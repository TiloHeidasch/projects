#!/bin/bash
# Independent host-side alarm. No Docker mutations, unlocks or job triggers.
set -eu
base=/mnt/user/nextcloud/.backup-control
last=/run/nextcloud-backup-alert
if [[ ! -e $base/state/alarm && ! -e $base/gate/hold ]]; then
  rm -f "$last"
  exit 0
fi
if [[ ! -e $base/state/alarm && -s $base/gate/hold && -s $base/state/run ]] &&
   [[ -f $base/state/heartbeat ]] && (( $(date +%s) - $(stat -c %Y "$base/state/heartbeat") < 60 )) &&
   [[ $(timeout 8 docker inspect -f '{{.State.Health.Status}}' nextcloud-nextcloud-backup-helper-1 2>/dev/null) == healthy ]] &&
   jq -e --rawfile hold "$base/gate/hold" '
      .runId+"\n"==$hold and .state!="blocked" and .state!="finished" and .state!="failed" and
      now-.started < (if .state=="prepared" then 21600 else 2100 end)' "$base/state/run" >/dev/null; then
  exit 0
fi
if [[ -e $last ]] && (( $(date +%s) - $(stat -c %Y "$last") < 900 )); then exit 0; fi
/usr/local/emhttp/webGui/scripts/notify -e 'Nextcloud Backup' -s 'Schreibpause prüfen' \
  -d 'Wiederanlauf unklar. Backrest-Lauf und Nextcloud-Journal prüfen, nicht automatisch entsperren.' -i alert
touch "$last"
