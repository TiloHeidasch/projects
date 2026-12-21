#!/bin/bash
# Fixed-snapshot audit on mini. This is a separate Compose job, never a stack update.
set -euo pipefail
umask 077
cd "$(dirname "$0")"
snapshot=f861de1635a9759e55912d9503650c850eff19f6d770185b2b7a63de4f74cb3e
path=/backup/nextcloud/db-backup/nextcloud.dump
br=backup-backrest-1
project=nc-verify-f861de16
compose=(docker compose --env-file /dev/null -p "$project" -f verify.yaml)
stage=preflight
dir=''
trap 'echo "Verification stopped: $stage" >&2' ERR
cleanup() {
  local rc=$?
  trap - ERR EXIT
  if [[ $dir =~ ^/dev/shm/nc-f861de16\.[a-zA-Z0-9]+$ ]]; then
    docker exec "$br" rm -rf -- "$dir" || rc=1
    docker exec "$br" sh -c 'test ! -e "$1"' _ "$dir" || rc=1
  fi
  if [[ -n $(docker ps -aq --filter "label=com.docker.compose.project=$project") ]]; then
    echo 'Unexpected remaining verification container' >&2
    rc=1
  fi
  if (( rc == 0 )); then echo 'Temporary restore removed, no verification container remains'; fi
  exit "$rc"
}
api() {
  docker exec -i "$br" curl -q -fsS --max-time 45 --noproxy '*' -H 'Content-Type: application/json' \
    --data-binary @- "http://localhost:9898/v1.Backrest/$1"
}
[[ $(docker inspect -f '{{.HostConfig.IpcMode}}' "$br") == private ]]
[[ $(docker exec "$br" df -Pk /dev/shm | awk 'END{print $4}') -gt 40000 ]]
[[ $(awk '/^MemAvailable:/{print $2}' /proc/meminfo) -gt 6291456 ]]
[[ $(awk '/^SwapTotal:/{print $2}' /proc/meminfo) == 0 ]]
[[ -z $(docker ps -aq --filter "label=com.docker.compose.project=$project") ]]
[[ -f check.sh && ! -L check.sh && $(stat -c %a check.sh) == 644 ]]
"${compose[@]}" config --format json | jq -e '.services | length==1 and (.verify |
  .network_mode=="none" and .user=="999:999" and .read_only and .cap_drop==["ALL"] and
  .logging.driver=="none" and (.volumes|length)==1 and .volumes[0].target=="/check.sh" and
  .volumes[0].read_only and (.ports==null) and (.environment==null))' >/dev/null
docker image inspect "$("${compose[@]}" config --images)" >/dev/null
trap cleanup EXIT
"${compose[@]}" run --rm --no-deps --pull never -T verify preflight </dev/null
stage=snapshot
api GetOperations <<<'{"selector":{}}' | jq -e --arg id "$snapshot" '
  any(.operations[]; .id=="10846" and .operationBackup!=null and .status=="STATUS_SUCCESS" and
    .planId=="nextcloud" and .snapshotId==$id) and
  all(.operations[]; .status!="STATUS_INPROGRESS" and .status!="STATUS_UNKNOWN" and
    (if .status=="STATUS_PENDING" then (.unixTimeStartMs|tonumber)>(now+600)*1000 else true end))' >/dev/null
# Only request the plan's repository identifier. No credentials leave Backrest.
request=$(docker exec "$br" jq -ce --arg id "$snapshot" '.plans[] | select(.id=="nextcloud") |
  {repoId:.repo,planId:.id,snapshotId:$id}' /config/config.json)
jq -c 'del(.planId) | .path="/backup/nextcloud/db-backup"' <<<"$request" | api ListSnapshotFiles |
  jq -e --arg path "$path" '[.entries[]|select(.path==$path and .type=="file" and .size=="25257008")] | length==1' >/dev/null
dir=$(docker exec "$br" mktemp -d /dev/shm/nc-f861de16.XXXXXXXX)
[[ $dir =~ ^/dev/shm/nc-f861de16\.[a-zA-Z0-9]+$ ]]
[[ $(docker exec "$br" stat -c %a "$dir") == 700 ]]
stage=extraction
op=$(jq -c --arg path "$path" --arg target "$dir/out" '.+{path:$path,target:$target}' <<<"$request" |
  api Restore | jq -er '.operationId | select(test("^[1-9][0-9]*$"))')
echo "Backrest restore operation=$op source=10846 snapshot=f861de16"
deadline=$((SECONDS+240))
while (( SECONDS < deadline )); do
  status=$(jq -nc --arg op "$op" '{selector:{ids:[$op]}}' | api GetOperations |
    jq -er --arg op "$op" --arg id "$snapshot" --arg path "$path" --arg target "$dir/out" '
      .operations[]|select(.id==$op and .snapshotId==$id and .operationRestore.path==$path and
        .operationRestore.target==$target)|.status')
  case $status in
    STATUS_SUCCESS) break ;;
    STATUS_PENDING|STATUS_INPROGRESS) sleep 2 ;;
    *) exit 1 ;;
  esac
done
[[ $status == STATUS_SUCCESS ]]
stage=transfer
file=$(docker exec "$br" find "$dir/out" -type f)
[[ $file == "$dir/out$path" || $file == "$dir/out/nextcloud.dump" ]]
[[ $(docker exec "$br" stat -c %s "$file") == 25257008 ]]
echo 'Verified single snapshot file (25257008 bytes); starting isolated PostgreSQL 14'
stage=database
# This pipeline runs entirely on mini. No dump material on stdout or disk.
docker exec "$br" cat "$file" | "${compose[@]}" run --rm --no-deps --pull never -T verify
