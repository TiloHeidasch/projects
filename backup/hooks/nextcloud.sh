#!/bin/bash
set -euo pipefail
# shellcheck source=backup/hooks/operations.sh
source /opt/nc-hooks/operations.sh
url=http://nextcloud-backup-helper:8080/backup
http=(curl -q -fsS --connect-timeout 4 --noproxy '*' -H @/run/secrets/nc-header)
status() { "${http[@]}" --max-time 10 "$url/status"; }

case ${1:-} in
  status) status | jq -e '{state,runId,started,maintenance,error}'; exit ;;
  prepare) event=START; expected=prepared; seconds=2100 ;;
  finish) event=END; expected=finished; seconds=210 ;;
  *) exit 64 ;;
esac
id=$(operations localhost | run_id "$event") || exit 1
if ! reply=$("${http[@]}" --max-time "$seconds" -X POST -H "X-Run-Id: $id" "$url/$1"); then
  # A late success must never turn a failed START into permission to upload.
  status | jq -ec --arg id "$id" 'select(.runId == $id) | {state,runId,error}' >&2 || :
  exit 1
fi
jq -se --arg id "$id" --arg expected "$expected" \
  'length==1 and (.[0] | .runId == $id and .state == $expected and .error == null and
    .maintenance == ($expected=="prepared"))' <<<"$reply" >/dev/null
if [[ $event == START ]]; then
  file=/backup/nextcloud/db-backup/nextcloud.dump
  [[ -f $file && ! -L $file && -r $file && -s $file && $(head -c5 "$file") == PGDMP ]]
fi
