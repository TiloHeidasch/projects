#!/usr/bin/env bash
# mini only. No service stops or cutover; never mount the live cluster in the upgrader.
set -euo pipefail
umask 077
cd "$(dirname "$0")"
old=ghcr.io/immich-app/postgres:14-vectorchord0.4.3-pgvectors0.2.0@sha256:bcf63357191b76a916ae5eb93464d65c07511da41e3bf7a8416db519b40b1c23
upgrade=ghcr.io/immich-app/postgres:19-vectorchord1.5.0-upgrade@sha256:2f889bba4bae8f4dea738d6211339cd062a9ff59793d8eeafc820e2874c4d5ed
runtime=$(awk '$1=="image:" {print $2}' pg19.yaml)
target=$(awk '$1=="source:" {print $2}' pg19.yaml)
source_dir=/mnt/user/immich-photo/database/postgres
data=/var/lib/postgresql/data
die() { echo "$*" >&2; exit 1; }
[[ $target == /mnt/user/immich-pg19/cluster && $runtime == ghcr.io/immich-app/postgres:19-*@sha256:* ]] || die 'Unexpected overlay'
mode=${1:---check}
case $mode in --check|--rehearse|--stage) ;; *) die 'Use --check, --rehearse or --stage' ;; esac
for image in "$old" "$upgrade" "$runtime"; do docker image inspect "$image" >/dev/null; done
if [[ $mode != --rehearse ]]; then
  share=${target%/*}
  [[ -d $share ]] || die "Missing exclusive Unraid share: $share. No migration."
  # Check the bind mount as PostgreSQL sees it; never create a missing share.
  fs=$(docker run --rm --network none --mount "type=bind,src=$share,dst=/probe,readonly" \
    --entrypoint stat "$runtime" -f -c %T /probe)
  case $fs in
    xfs|btrfs|zfs|ext2/ext3|ext4|f2fs) ;;
    *) die "Unsupported PostgreSQL storage ($fs) on $share. No migration." ;;
  esac
  [[ ! -e $target && ! -L $target && $(cat "$source_dir/PG_VERSION") == 14 ]] || die 'Check source version and occupied target'
  links=$(find "$source_dir" -type l -print -quit)
  [[ -z $links ]] || die 'External links require manual review'
  size=$(du -sk "$source_dir" | cut -f1)
  free=$(df -Pk "$share" | awk 'END {print $4}')
  ((free > 3 * size + 1048576)) || die 'Insufficient space for copy and upgrade'
  echo "PG14 source, Unraid share ($fs), space and images checked."
  if [[ $mode == --check ]]; then exit 0; fi
fi

container=
stop_test() {
  if [[ -n $container ]]; then
    docker stop -t 120 "$container" >/dev/null
    docker rm -v "$container" >/dev/null
    container=
  fi
}
trap stop_test EXIT
sql() { docker exec "$container" psql -X -v ON_ERROR_STOP=1 -U immich -d immich -Atc "$1"; }
start_test() {
  local image=$1 major=$2
  shift 2
  container=$(docker run -d --network none --shm-size 128m --mount "type=bind,src=$target,dst=$data" \
    -e POSTGRES_USER=immich -e POSTGRES_DB=immich "$@" "$image")
  for ((i=0; i<600; i++)); do
    [[ $(docker inspect -f '{{.State.Running}}' "$container") == true ]] || die "Test container stopped: $image"
    if docker exec "$container" grep -qx postgres /proc/1/comm && \
       [[ $(sql 'SHOW server_version_num' 2>/dev/null) == "$major"???? ]]; then return; fi
    sleep 2
  done
  die 'Timed out waiting for the final PostgreSQL process'
}

if [[ $mode == --rehearse ]]; then
  [[ $(stat -f -c %T /dev/shm) == tmpfs ]] || die 'Missing temporary RAM filesystem'
  trial=$(mktemp -d /dev/shm/immich-pg19-trial.XXXXXXXX)
  target=$trial/source
  mkdir "$target"
  echo "Synthetic trial: $target"
  start_test "$old" 14 -e POSTGRES_HOST_AUTH_METHOD=trust
  sql 'CREATE EXTENSION vector; CREATE EXTENSION vchord; CREATE TABLE asset(id integer PRIMARY KEY); INSERT INTO asset VALUES (1),(2); CREATE TABLE smart_search(id integer, embedding vector(3)); INSERT INTO smart_search VALUES (1, ARRAY[1,2,3]);'
  expected='2|1'
  stop_test
  source_dir=$target
  target=$trial/copy
else
  source ../08_backup_guard.sh
  require_idle guard_deploy
  [[ $(docker inspect -f '{{.State.Status}}' immich-immich-server-1) == exited && $(docker inspect -f '{{.State.Status}}' immich-database-1) == exited ]] || die 'Stop Immich and PostgreSQL first'
  [[ $(docker inspect -f '{{range .Mounts}}{{if eq .Destination "/var/lib/postgresql/data"}}{{.Source}}{{end}}{{end}}' immich-database-1) == "$source_dir" ]] || die 'Unexpected source mount'
  [[ ! -e $source_dir/postmaster.pid && ${2:-} =~ ^[1-9][0-9]*\|[0-9]+$ ]] || die 'Need a stopped cluster and counts: --stage "assets|embeddings"'
  expected=$2
fi
mkdir -m 700 "$target"
cp -a "$source_dir/." "$target/"
diff -qr "$source_dir" "$target" >/dev/null || die 'Copy differs from source'
[[ $(cat "$target/PG_VERSION") == 14 && ! -e $target/19 ]] || die 'Expected only PG14 on the copy'
docker run --rm --network none --mount "type=bind,src=$target,dst=$data,readonly" \
  -e LC_ALL=C --entrypoint /usr/lib/postgresql/14/bin/pg_controldata "$old" "$data" |
  grep -E '^Database cluster state: +shut down$' || die 'Unclean shutdown; do not migrate'
start_test "$upgrade" 19 -e PGDATA="$data/19"
stop_test
start_test "$runtime" 19 -e PGDATA="$data/19"
[[ $(sql 'SELECT (SELECT count(*) FROM asset), (SELECT count(*) FROM smart_search)') == "$expected" ]] || die 'Row counts differ'
sql 'ALTER EXTENSION vector UPDATE; CREATE EXTENSION IF NOT EXISTS vchord CASCADE;'
[[ $(sql "SELECT extversion FROM pg_extension WHERE extname='vchord'") == 1.5.0 ]] || die 'Unexpected VectorChord version'
docker exec "$container" /usr/local/bin/healthcheck.sh
sql 'SHOW server_version; SHOW data_checksums;'
stop_test
echo "Verified PostgreSQL 19, VectorChord 1.5.0 and counts $expected. No cutover."
if [[ $mode == --rehearse && $trial == /dev/shm/immich-pg19-trial.???????? ]]; then
  rm -rf -- "$trial"
fi
