#!/bin/bash
# Fail closed on host side; the helper cannot and must not inspect Docker.
set -euo pipefail
# shellcheck source=immich/storage-path.sh
source "$(dirname "$0")/storage-path.sh"
for share in immich-photo immich-backup; do
  [[ -d /mnt/user/$share && ! -L /mnt/user/$share ]]
  for opt in shareExport shareExportNFS; do
    grep -qx "$opt=\"-\"" < <(tr -d '\r' <"/boot/config/shares/$share.cfg")
  done
done
command -v testparm >/dev/null && command -v exportfs >/dev/null || exit 1
paths=$(testparm -s 2>/dev/null | sed -n 's/^[[:space:]]*path = //p')
exports=$(exportfs -v | awk '/^\//{print $1}')
while IFS= read -r path; do
  [[ -n $path ]] || continue
  resolved=$(realpath -e -- "$path") || exit 1
  if grep -Eq "$watched_path" <<<"$path"$'\n'"$resolved"; then exit 1; fi
done <<<"$paths"$'\n'"$exports"
mapfile -t containers < <(docker ps -aq)
(( ${#containers[@]} > 0 ))
mounts=$(docker inspect "${containers[@]}" | jq -r '
  .[] | .Name as $name | .Mounts[]? | select(.RW) |
  [$name,.Source,.Destination] | @tsv') || exit 1
while IFS=$'\t' read -r name source target; do
  [[ -n $name ]] || continue
  [[ $source == /* && $target == /* ]] || exit 1
  resolved=$(realpath -e -- "$source") || exit 1
  if grep -Eq "$watched_path" <<<"$source"$'\n'"$resolved"; then
    case "$name:$source:$target" in
      /immich-immich-server-1:/mnt/user/immich-photo:/data|\
      /immich-immich-server-1:/mnt/user/immich-backup/.control/server:/ack|\
      /immich-immich-machine-learning-1:/mnt/user/immich-photo/machine-learning:/cache|\
      /immich-immich-machine-learning-1:/mnt/user/immich-backup/.control/ml:/ack|\
      /immich-database-1:/mnt/user/immich-photo/database/postgres:/var/lib/postgresql/data|\
      /immich-immich-backup-helper-1:/mnt/user/immich-backup/.control/gate:/gate|\
      /immich-immich-backup-helper-1:/mnt/user/immich-backup/.control/state:/state|\
      /immich-immich-backup-helper-1:/mnt/user/immich-backup/dump:/dump) ;;
      *) exit 1 ;;
    esac
  fi
done <<<"$mounts"
