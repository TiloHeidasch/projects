#!/bin/bash
# Only for the disposable, network-isolated Immich v4 laboratory.
set -euo pipefail
[[ $(hostname) == immich-offline-lab && $EUID == 0 && ! -d /mnt/user ]]
# shellcheck source=immich/control/backup.sh
source /opt/immich/backup.sh
: "${auth:?lab authorization required}" "${url:?lab URL required}"
test_run=123-1797894567123
pending() { [[ ! -e /tmp/cancel-start ]]; }
worker() {
  bash -c 'source /opt/immich/backup.sh
    pending() { [[ ! -e /tmp/cancel-start ]]; }
    load; id=$2; "$1"' _ "$1" "$2"
}
reject() {
  local rc=0
  (set -e; trap - EXIT; "$@") >/dev/null 2>&1 || rc=$?
  ((rc!=0))
}
assert_online() { online && [[ ! -e /gate/hold && ! -e /gate/server.request && ! -e /gate/ml.request ]]; }
assert_paused() {
  # The sourced state machine reads these variables.
  # shellcheck disable=SC2034,SC2154
  (load; id=$previous; assert_pause)
  if curl -q -fs --max-time 2 http://immich-server:2283/api/server/ping >/dev/null; then exit 1; fi
}

# Existing native dump in progress must fail without modifying state.
touch /native/fixture.sql.gz.tmp
reject worker prepare "$test_run"
[[ ! -e /state/run && ! -e /gate/hold ]]
rm /native/fixture.sql.gz.tmp

# Exercise real HTTP drain with a synthetic slow upload and an active BullMQ
# item. The queue item is synthetic and only exists in the lab Valkey.
cp /app/build/www/apple-icon-180.png /tmp/slow.png
truncate -s 2M /tmp/slow.png
printf '%s\n' "$auth" | curl -q -fsS -H @- --limit-rate 256k \
  -F 'assetData=@/tmp/slow.png;type=image/png' -F 'deviceAssetId=slow-fixture' \
  -F 'deviceId=lab' -F 'fileCreatedAt=2026-12-20T09:00:00Z' \
  -F 'fileModifiedAt=2026-12-20T09:00:00Z' "$url/assets" >/tmp/upload-result & upload=$!
sleep 2
redis-cli LPUSH immich_bull:metadataExtraction:active lab-in-progress >/dev/null
worker prepare "$test_run" & preparing=$!
for ((i=0;i<30;i++)); do [[ -s /gate/server.request ]] && break; sleep .2; done
[[ -s /gate/server.request ]]
kill -0 "$upload"
wait "$upload"
for ((i=0;i<60;i++)); do
  [[ $(redis-cli --raw HEXISTS immich_bull:metadataExtraction:meta paused) == 1 ]] && break
  sleep .2
done
[[ $(redis-cli --raw HEXISTS immich_bull:metadataExtraction:meta paused) == 1 ]]
kill -0 "$preparing"
redis-cli LREM immich_bull:metadataExtraction:active 1 lab-in-progress >/dev/null
wait "$preparing"
assert_paused
if [[ ${SERVER_WRITER_PID:-} =~ ^[0-9]+$ ]]; then
  kill -TERM "$SERVER_WRITER_PID"
  for ((i=0;i<30;i++)); do
    flock -n /gate/server.lease true && break
    sleep .2
  done
  flock -n /gate/server.lease true
  bash /opt/immich/writer.sh server &
  restarted=$!
  sleep 2
  kill -0 "$restarted"
  assert_paused
  echo 'PASS server writer restart retained pause'
else
  echo 'SKIP writer restart: supervisor PID unavailable'
fi
worker prepare "$test_run"
reject worker prepare 124-1797894567124
reject worker finish 124-1797894567124
mkdir -p /tmp/repository /tmp/fixture
printf 'laboratory-original\n' >/tmp/fixture/original
export RESTIC_REPOSITORY=/tmp/repository RESTIC_PASSWORD=lab-only
restic -q init
restic -q backup /dump/immich.sql.gz /tmp/fixture/original
# A failed SFTP transfer must not release the pause. The laboratory has no
# SSH server; the destination is loopback and cannot reach production.
if command -v ssh >/dev/null; then
  rc=0
  RESTIC_REPOSITORY=sftp:localhost:/nonexistent timeout 15 restic -q backup /tmp/fixture/original >/dev/null 2>&1 || rc=$?
  if (( rc == 0 || rc == 124 )); then
    echo 'SFTP failure was not observed before the timeout' >&2
    exit 1
  fi
  assert_paused
  echo 'PASS failed SFTP retained pause'
else
  echo 'SKIP SFTP: SSH client unavailable'
fi
worker finish "$test_run"
assert_online
worker finish "$test_run"
echo 'PASS slow upload, active queue, IDs, snapshot and recovery'

# The freshly snapshotted SQL must restore using the extension-capable image.
restic -q restore latest --target /tmp/restore
gzip -t /tmp/restore/dump/immich.sql.gz
chroot /pg /usr/lib/postgresql/14/bin/createdb -h localhost -U postgres restored
gzip -dc /tmp/restore/dump/immich.sql.gz | sed "s/^SELECT pg_catalog.set_config('search_path', '', false);$/SELECT pg_catalog.set_config('search_path', 'public, pg_catalog', true);/" |
  chroot /pg /usr/lib/postgresql/14/bin/psql -h localhost -U postgres -d restored -Xq --single-transaction -v ON_ERROR_STOP=1 >/dev/null
chroot /pg /usr/lib/postgresql/14/bin/psql -h localhost -U postgres -d restored -XAt -c "select count(*)>0 and (select extversion='0.4.3' from pg_extension where extname='vchord') from asset" | grep -qx t
echo 'PASS real PostgreSQL 14 + vchord/vector dump restored'

# A failed producer must not publish the older dump as a fresh run.
cp /dump/immich.sql.gz /tmp/old.gz
mkdir -p /tmp/fail-dump
cp /bin/false /tmp/fail-dump/pg_dump
reject env PATH="/tmp/fail-dump:$PATH" bash -c 'source /opt/immich/backup.sh; pending(){ return 0; }; load; id=125-1797894567125; prepare'
cmp /tmp/old.gz /dump/immich.sql.gz
assert_online
touch /tmp/cancel-start
reject worker prepare 126-1797894567126
rm /tmp/cancel-start
assert_online
echo 'PASS native dump conflict, failing producer and cancelled START'

# Recovery without an END hook consults the operation status. Simulate only
# Backrest's read-only API response; all pause/release operations are real.
recover_run=127-1797894567127
worker prepare "$recover_run"
export MOCK_RUN="$recover_run" MOCK_STATUS=active
curl() {
  if [[ " $* " == *' /v1.Backrest/GetOperations '* || " $* " == *'/v1.Backrest/GetOperations'* ]]; then
    jq -nc --arg id "${MOCK_RUN%-*}" --arg start "${MOCK_RUN#*-}" --arg status "$MOCK_STATUS" '
      {operations:[{planId:"immich",id:$id,unixTimeStartMs:$start,operationBackup:{dryRun:false},
        status:(if $status=="active" then "STATUS_INPROGRESS" else "STATUS_SUCCESS" end),
        unixTimeEndMs:(if $status=="active" then null else "1797894568000" end)}]}'
  else
    command curl "$@"
  fi
}
export -f curl
reject bash /opt/immich/backup.sh recover "$recover_run"
assert_paused
export MOCK_STATUS=terminal
bash /opt/immich/backup.sh recover "$recover_run"
assert_online
unset -f curl
unset MOCK_RUN MOCK_STATUS
echo 'PASS missing END remains paused while active and recovers after terminal status'
