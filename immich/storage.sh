#!/bin/bash
# Fail closed on host side; the helper cannot and must not inspect Docker.
set -euo pipefail
# shellcheck source=immich/storage-path.sh
source "$(dirname "$0")/storage-path.sh"
# shellcheck source=immich/mount-aliases.sh
source "$(dirname "$0")/mount-aliases.sh"
command -v findmnt >/dev/null || exit 1
mount_table=$(findmnt -rn -o TARGET,SOURCE,FSTYPE) || exit 1
check_mount_aliases <<<"$mount_table"
for share in immich-photo immich-db-backup; do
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
docker inspect "${containers[@]}" | jq -e '
  all(.[];
    if .Name=="/immich-immich-server-1" or (.Config.Labels["com.docker.compose.service"] // "")=="immich-server" then
      .Name=="/immich-immich-server-1" and
      .HostConfig.Privileged==false and
      ((.HostConfig.CapAdd // []) | length)==0 and
      ((.HostConfig.Devices // []) | length)==0 and
      .HostConfig.PidMode!="host" and .HostConfig.NetworkMode!="host"
    else true end)' >/dev/null
mounts=$(docker inspect "${containers[@]}" | jq -r '
  .[] | .Name as $name | .Mounts[]? |
  [$name,.Source,.Destination,.RW] | @tsv') || exit 1
while IFS=$'\t' read -r name source target writable; do
  [[ -n $name ]] || continue
  [[ $source == /* && $target == /* && ( $writable == true || $writable == false ) ]] || exit 1
  if [[ $name == /immich-immich-server-1 ]]; then
    allowed_server_mount "$source" "$target" "$writable" || exit 1
  fi
  resolved=$(realpath -e -- "$source") || exit 1
  if grep -Eq "$watched_path" <<<"$source"$'\n'"$resolved"; then
    allowed_watched_mount "$name" "$source" "$target" "$writable" || exit 1
  fi
done <<<"$mounts"
