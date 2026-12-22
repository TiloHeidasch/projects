#!/bin/bash
set -euo pipefail
umask 077
cd "$(dirname "$0")"
bash storage.sh || { echo 'Immich: check exports, private immich-db-backup share and writers' >&2; exit 1; }
docker compose -f compose.yaml -f compose.override.yaml -f compose.backup.yaml config --format json | jq -e '
  .services["immich-server"] as $server |
  $server.environment.IMMICH_VERSION=="v4.0.1" and
  any($server.volumes[]; .target=="/data" and .source=="/mnt/user/immich-photo") and
  (.services["immich-backup-helper"].user=="999:999")' >/dev/null
base=/mnt/user/immich-db-backup
root=$base/.control
for dir in "$root" "$root"/{gate,state,server,ml} "$base/dump"; do
  if [[ ! -e $dir ]]; then install -d -m 0700 -o 999 -g 999 "$dir"; fi
  [[ -d $dir && ! -L $dir && $(stat -c %u:%g:%a "$dir") == 999:999:700 ]]
done
for file in "$root/state/lock" "$root/gate/"{server,ml}.{lock,lease}; do
  if [[ ! -e $file && ! -L $file ]]; then install -m 0600 -o 999 -g 999 /dev/null "$file"; fi
  [[ -f $file && ! -L $file && $(stat -c %u:%g:%a "$file") == 999:999:600 ]]
done
for file in "$root/gate/"{server,ml}.lock; do
  (exec 8<"$file"; flock -sn 8; rc=0; flock -xn -E 75 "$file" true || rc=$?; [[ $rc == 75 ]])
done
header=$root/authorization
if [[ ! -e $header && ! -L $header ]]; then
  tmp=$(mktemp "$root/.new.XXXXXXXX")
  trap 'rm -f "$tmp"' EXIT
  { printf 'Authorization: Bearer '; openssl rand -hex 32; } >"$tmp"
  chown 999:999 "$tmp"
  chmod 0400 "$tmp"
  mv -nT "$tmp" "$header"
fi
[[ ! -L $header && -f $header && $(stat -c %u:%g:%a "$header") == 999:999:400 && $(wc -c <"$header") == 87 ]]
grep -qxE 'Authorization: Bearer [a-f0-9]{64}' "$header"
if ! docker network inspect immich_backup_control >/dev/null 2>&1; then
  docker network create --internal --driver bridge immich_backup_control >/dev/null
fi
docker network inspect immich_backup_control | jq -e 'length==1 and .[0].Internal and .[0].Driver=="bridge" and
  all(.[0].Containers[]?; .Name=="backup-backrest-1" or .Name=="immich-immich-backup-helper-1")' >/dev/null
watch=/boot/config/plugins/dynamix/immich-backup-watch.cron
entry='* * * * * /bin/bash /boot/config/plugins/compose.manager/projects/immich/watch.sh'
if [[ ! -e $watch ]]; then printf '%s\n' "$entry" >"$watch"; /usr/local/sbin/update_cron; fi
[[ $(<"$watch") == "$entry" ]]
touch "$root/state/storage-ok"
