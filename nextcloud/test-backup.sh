#!/bin/bash
# shellcheck disable=SC2329
# Run from the Git root, as a non-root user with PostgreSQL 14 and restic in PATH.
set -euo pipefail
umask 077
[[ $EUID != 0 && $(pg_dump --version) == *' 14.'* ]]
work=$(mktemp -d)
trap 'pg_ctl -D "$work/cluster" -m immediate stop >/dev/null 2>&1 || :; rm -rf "$work"' EXIT
DB_USER=$(id -un) DB_PASSWORD='' DB_DATABASE=postgres
source nextcloud/helper/backup.sh
source backup/hooks/operations.sh
source nextcloud/helper/server.sh
state_dir=$work/state dump_dir=$work/dump gate=$work
mkdir "$state_dir" "$dump_dir" "$work/files"
export PGHOST=$work PGPORT=55439
unset PGSERVICE PGSERVICEFILE PGHOSTADDR PGOPTIONS RESTIC_PASSWORD RESTIC_PASSWORD_FILE RESTIC_PASSWORD_COMMAND RESTIC_REPOSITORY_FILE
initdb -D "$work/cluster" -A trust --no-locale >/dev/null
pg_ctl -D "$work/cluster" -o "-h '' -k '$work' -p $PGPORT" -l "$work/log" start >/dev/null
psql -Xq -c "CREATE TABLE fixture AS SELECT 42 AS value"
printf 'fixture' >"$work/files/document"
export RESTIC_REPOSITORY=$work/restic RESTIC_CACHE_DIR=$work/cache
repo() { restic --insecure-no-password -q "$@"; }
repo init

# Model Nextcloud and its writer barrier only. Use real pg_dump, pg_restore and restic.
maintenance() { if [[ -e $work/on ]]; then echo true; else echo false; fi; }
occ() { case $2 in --on) touch "$work/on" ;; --off) rm "$work/on" ;; *) return 1 ;; esac; }
available() { [[ ! -e $work/on ]]; }
if [[ $OSTYPE == darwin* ]]; then
  timeout() { shift; "$@"; }
  sync() { command sync; }
fi
worker() { load_run; id=$2; "$1"; }
reject() {
  # A separate shell is essential: an if/! around the worker disables errexit.
  set +e
  (set -e; trap - EXIT; "$@") 2>/dev/null
  local rc=$?
  set -e
  [[ $rc != 0 ]]
}
one=101-1797886093991 two=102-1797886094991
reject worker prepare "$one"
[[ ! -e $state_dir/run && ! -e $work/on ]]
writers_supported() { return 0; }
start_pending() { return 0; }
pause_and_drain() { touch "$work/paused"; paused=true; }
fingerprint() { echo test-config; }
own_hold() { [[ -e $work/paused ]]; }
resume_own_pause() { rm "$work/paused"; }
touch "$work/on"
reject worker prepare "$one"
[[ -e $work/on && ! -e $state_dir/run ]]
rm "$work/on"
(trap - EXIT; worker prepare "$one")
[[ -e $work/paused && -e $work/on ]]
worker prepare "$one"
reject worker prepare "$two"
reject worker finish "$two"
repo backup "$work/files" "$dump_dir/nextcloud.dump"
worker finish "$one"
worker finish "$one"
repo restore latest --target "$work/out"
cmp "$work/files/document" "$work/out$work/files/document"
createdb restored
pg_restore -e -d restored "$work/out$dump_dir/nextcloud.dump"
[[ $(psql -XAt -d restored -c 'SELECT value FROM fixture') == 42 ]]
cp "$dump_dir/nextcloud.dump" "$work/old"
failed_start() {
  pg_dump() { return 7; }
  worker prepare "$two"
  repo backup "$dump_dir/nextcloud.dump"
}
reject failed_start
cmp "$dump_dir/nextcloud.dump" "$work/old"
[[ $(repo snapshots --json | jq length) == 1 && ! -e $work/on && ! -e $work/paused ]]
[[ $(jq -r .state "$state_dir/run") == failed ]]
reject worker finish "$one"
three=103-1797886095991
(trap - EXIT; worker prepare "$three")
reject worker finish "$one"
[[ -e $work/on ]]
# Transport failure against an isolated nonfunctional SFTP command.
reject restic --insecure-no-password -r sftp:localhost:/unused -o sftp.command=false backup "$dump_dir/nextcloud.dump"
worker finish "$three"
[[ ! -e $work/on && ! -e $work/paused ]]

fixture='{"operations":[{"planId":"nextcloud","id":"101","flowId":"101","status":"STATUS_INPROGRESS","unixTimeStartMs":"1797886093991","operationBackup":{}},{"planId":"nextcloud","flowId":"101","status":"STATUS_INPROGRESS","operationRunHook":{"condition":"CONDITION_SNAPSHOT_START","parentOp":"101","name":"command hook plan/nextcloud/hook/0"}}]}'
[[ $(run_id START <<<"$fixture") == "$one" ]]
[[ $(run_id END <<<"${fixture/START/END}") == "$one" ]]
reject run_id START < <(jq '.operations[0].operationBackup.dryRun=true' <<<"$fixture")
reject run_id START < <(jq '.operations += [.operations[1]]' <<<"$fixture")
terminal=$(jq '.operations[0] += {status:"STATUS_USER_CANCELLED",unixTimeEndMs:"1797886095991"}' <<<"$fixture")
confirmed_stop "$one" <<<"$terminal"
reject confirmed_stop "$two" <<<"$terminal"
reject confirmed_stop "$one" <<<"${terminal/USER_CANCELLED/SYSTEM_CANCELLED}"
reject confirmed_stop "$one" <<<"$fixture"
confirmed_stop "$one" <<<"${terminal/USER_CANCELLED/SUCCESS}"
confirmed_stop "$one" <<<"${terminal/USER_CANCELLED/WARNING}"
reject confirmed_stop "$one" <<<"${terminal/USER_CANCELLED/ERROR}"
confirmed_stop "$one" < <(jq '.operations[].status="STATUS_ERROR"' <<<"$terminal")
header=$work/header
{ printf 'Authorization: Bearer '; openssl rand -hex 32; } >"$header"
report() { echo '{"state":"idle"}'; }
probe() { (trap - EXIT; request) | tr -d '\r' | grep -q "^HTTP/1.1 $1 "; }
printf 'GET /backup/status HTTP/1.1\r\n\r\n' | probe 401
printf 'GET /backup/status HTTP/1.1\r\nAuthorization: invalid\r\n\r\n' | probe 401
printf 'GET /backup/status HTTP/1.1\r\n%s\r\n\r\n' "$(<"$header")" | probe 200
echo 'Isolated backup checks passed'
