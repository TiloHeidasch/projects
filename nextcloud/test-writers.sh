#!/bin/bash
# Disposable, offline single-host Linux lab ONLY. Requires Nextcloud test user
# test, a synthetic OC_PASS, PostgreSQL, Apache + cron supervisors and the same
# paths as the Compose mounts. Never run in a deployed stack.
set -euo pipefail
[[ $EUID == 0 && $(hostname) == nc-gate-lab && ! -d /mnt/user && $DB_DATABASE == cloud ]]
[[ -n ${OC_PASS:-} && -f /run/disposable-fixture ]]
cd /var/www/html
trap 'echo "writer test failed at line $LINENO" >&2' ERR
app() { su -s /bin/sh www-data -c "$1"; }
worker() {
  # Each call starts a fresh helper process. Only Backrest event delivery is mocked.
  app "bash -ec 'source /opt/helper/backup.sh; exec 9>/state/lock; flock -n 9; load_run;
    start_pending() { test ! -e /run/cancel-start; }; id=$2; $1'"
}
dav() {
  printf 'user = "test:%s"\n' "$OC_PASS" | curl -q -K - -fsS --max-time 60 "$@" \
    http://localhost/remote.php/dav/files/test/writer-test.bin
}
assert_online() {
  [[ ! -e /gate/hold ]]
  curl -fsS http://localhost/status.php | jq -e '.installed and .maintenance==false' >/dev/null
  app 'bash /opt/gate/gate.sh occ status --output=json' | jq -e '.maintenance==false' >/dev/null
}
assert_closed() {
  [[ -s /gate/hold ]]
  if curl -s --max-time 2 http://localhost/status.php >/dev/null; then exit 1; fi
  if app 'bash /opt/gate/gate.sh job'; then exit 1; else [[ $? == 75 ]]; fi
  if app 'bash /opt/gate/gate.sh occ status'; then exit 1; else [[ $? == 75 ]]; fi
  # shellcheck disable=SC2016
  app 'bash -ec "source /opt/helper/backup.sh; load_run; id=\$previous; assert_pause"'
  app 'bash -ec "source /opt/helper/backup.sh; source /opt/helper/server.sh; report"' |
    jq -e '.maintenance == true and .state=="prepared" and .error==null' >/dev/null
}
tree_digest() {
  find config data -type f -exec sha256sum {} + | LC_ALL=C sort | sha256sum
}
one=101-1797886093991 two=102-1797886094991 three=103-1797886095991
if [[ ${1:-} == reboot ]]; then
  assert_closed
  # No END arrived. Exercise the actual recovery worker against a local fixture
  # of the read-only Backrest operations endpoint, also checked under flock.
  grep -Eq '^127\.0\.0\.1[[:space:]].*\bbackrest\b' /etc/hosts
  cat >/run/lab-operation.sh <<'SH'
while IFS= read -r line && [[ $line != $'\r' ]]; do
  if [[ $line == Content-Length:* ]]; then bytes=${line#*: }; fi
done
IFS= read -r -N "${bytes%$'\r'}" _
printf 'HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Type: application/json\r\n\r\n'
printf '{"operations":[{"id":"103","planId":"nextcloud","unixTimeStartMs":"1797886095991","unixTimeEndMs":"1797886099999","operationBackup":{},"status":"STATUS_SUCCESS"}]}'
SH
  socat TCP4-LISTEN:9898,bind=127.0.0.1,reuseaddr,fork 'EXEC:bash /run/lab-operation.sh' & mock=$!
  trap 'kill "$mock"' EXIT
  for ((i=0; i<30; i++)); do
    if curl -q -fs -d '{}' http://backrest:9898/v1.Backrest/GetOperations >/dev/null; then break; fi
    sleep .1
  done
  app 'bash -ec "source /opt/helper/backup.sh; source /opt/nc-hooks/operations.sh; source /opt/helper/server.sh; check_job"'
  assert_online
  echo 'PASS reboot: no END, closed until confirmed terminal status, online afterwards'
  app 'bash /opt/gate/gate.sh occ maintenance:mode --on' >/dev/null
  if worker prepare 106-1797886098991; then exit 1; fi
  app 'php occ status --output=json' | jq -e '.maintenance' >/dev/null
  echo 'PASS preexisting maintenance remains enabled'
  app 'bash /opt/gate/gate.sh occ maintenance:mode --off' >/dev/null
  worker prepare 107-1797886099991
  touch config/config.php
  if worker finish 107-1797886099991; then exit 1; fi
  [[ -s /gate/hold ]]
  jq -e '.state=="blocked" and .owned and .paused' /state/run >/dev/null
  app 'timeout 2 bash -c "source /opt/helper/backup.sh; source /opt/helper/server.sh; watchdog"' || [[ $? == 124 ]]
  [[ -e /state/alarm ]]
  echo 'PASS changed ownership leaves pause in place and triggers alarm'
  exit
fi
assert_online
dd if=/dev/urandom of=/tmp/fixture bs=1M count=2 2>/dev/null
dav -T /tmp/fixture
dav --limit-rate 192k -o /tmp/download & download=$!
dav --limit-rate 256k -T /tmp/fixture & upload=$!
# Stop a real cron.php child inside its lock to make the overlap deterministic.
app 'bash /opt/gate/gate.sh job' & job=$!
for ((i=0; i<200; i++)); do
  child=$(pgrep -f '^php -f /var/www/html/cron.php$' || :)
  if [[ -n $child ]]; then kill -STOP "$child"; break; fi
  sleep .01
done
[[ -n $child ]]
if app 'bash /opt/gate/gate.sh job'; then exit 1; else [[ $? == 75 ]]; fi
worker prepare "$one" & prep=$!
echo 'Preparing with WebDAV and cron active'
for ((i=0; i<100; i++)); do [[ ! -s /gate/hold ]] || break; sleep .1; done
[[ -s /gate/hold ]]
kill -0 "$download"
kill -0 "$upload"
for ((i=0; i<40; i++)); do
  if ! curl -s --max-time 1 http://localhost/status.php >/dev/null; then break; fi
  sleep .1
done
(( i < 40 ))
kill -0 "$upload"
if dav -T /etc/hosts >/dev/null 2>&1; then exit 1; fi
wait "$upload"
wait "$download"
echo 'WebDAV completed'
cmp /tmp/fixture /tmp/download
kill -0 "$prep"
[[ ! -e /dump/nextcloud.dump ]]
kill -CONT "$child"
wait "$job"
echo 'Cron completed'
wait "$prep"
echo 'Prepared'
assert_closed
before=$(tree_digest)
repo=(restic -q --insecure-no-password -r sftp:localhost:/tmp/lab-repo -o sftp.command=/usr/lib/ssh/sftp-server)
"${repo[@]}" init
"${repo[@]}" backup config data /dump/nextcloud.dump & backup=$!
assert_closed
wait "$backup"
[[ $(tree_digest) == "$before" ]]
worker finish "$one"
assert_online
dav -o /tmp/after
cmp /tmp/fixture /tmp/after
echo 'PASS concurrent DAV GET/PUT + cron, SFTP snapshot, unchanged sources and resume'
worker prepare "$two"
if restic -q --insecure-no-password -r sftp:localhost:/unused -o sftp.command=false backup /dump/nextcloud.dump 2>/dev/null; then exit 1; fi
assert_closed
worker finish "$two"
assert_online
echo 'PASS transport failure and resume'
touch /run/cancel-start
if worker prepare 104-1797886096991; then exit 1; fi
rm /run/cancel-start
assert_online
echo 'PASS aborted prepare and resume'
worker prepare "$three"
assert_closed
echo 'READY for offline restart test'
