#!/bin/bash
set -euo pipefail
# shellcheck source=backup/hooks/immich-operations.sh
source /opt/immich/immich-operations.sh
url=http://immich-backup-helper:8080/backup
http=(curl -q -fsS --noproxy '*' --connect-timeout 5 -H @/run/secrets/immich-header)
status() { "${http[@]}" --max-time 10 "$url/status"; }
case ${1:-} in
  status) status | jq -e '{state,runId,started,paused,error}'; exit ;;
  prepare) event=START; expected=prepared; limit=1800 ;;
  finish) event=END; expected=finished; limit=360 ;;
  *) exit 64 ;;
esac
id=$(immich_operations localhost | immich_run "$event")
if ! body=$("${http[@]}" --max-time "$limit" -X POST -H "X-Run-Id: $id" "$url/$1"); then
  status | jq -ec --arg id "$id" 'select(.runId==$id)|{state,runId,error}' >&2 || :
  exit 1
fi
jq -se --arg id "$id" --arg expected "$expected" 'length==1 and (.[0] |
  .runId==$id and .state==$expected and .error==null and .paused==($expected=="prepared"))' <<<"$body" >/dev/null
if [[ $event == START ]]; then
  dump=/backup/immich-photo/backups/backrest/immich.sql.gz
  [[ -f $dump && ! -L $dump && -s $dump && -r $dump ]]
  [[ $(sha256sum "$dump" | cut -d' ' -f1) == "$(jq -er '.digest' <<<"$body")" ]]
fi
