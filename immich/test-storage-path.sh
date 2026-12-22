#!/bin/bash
# Checks the common path classifier; it does not prove symlink safety.
set -euo pipefail
# shellcheck source=immich/storage-path.sh
source "$(dirname "$0")/storage-path.sh"
for path in / /mnt /mnt/ /mnt/user /mnt/user/immich-photo /mnt/disk4/immich-photo/upload /mnt/pool2/immich-db-backup/dump; do
  grep -Eq "$watched_path" <<<"$path"
  jq -en --arg pattern "$watched_path" --arg path "$path" '$path|test($pattern)' >/dev/null
done
for path in /mnt/user/appdata /mnt/user/immich-photographs /var/lib/docker; do
  if grep -Eq "$watched_path" <<<"$path"; then echo 'Unexpected path match' >&2; exit 1; fi
  if jq -en --arg pattern "$watched_path" --arg path "$path" '$path|test($pattern)' >/dev/null; then exit 1; fi
done
allowed_watched_mount /immich-immich-server-1 /mnt/user/immich-photo /data true
allowed_watched_mount /immich-immich-server-1 /mnt/user/immich-db-backup/.control/gate /gate false
allowed_server_mount /mnt/user/immich-photo /data true
allowed_server_mount /etc/localtime /etc/localtime false
allowed_watched_mount /backup-backrest-1 /mnt/user /backup false
if allowed_watched_mount /unknown-container /mnt/user/immich-db-backup/dump /dump false; then
  echo 'Unknown container read-only access to the dump was accepted' >&2
  exit 1
fi
if allowed_server_mount /var/run/docker.sock /var/run/docker.sock false; then
  echo 'Server access to the Docker socket was accepted' >&2
  exit 1
fi
if allowed_watched_mount /immich-immich-server-1 /mnt/user/immich-db-backup/dump /dump false; then
  echo 'Server read-only access to the dump was accepted' >&2
  exit 1
fi
if allowed_watched_mount /immich-immich-server-1 /mnt/user/immich-db-backup /backup false; then
  echo 'Server read-only access to the backup parent was accepted' >&2
  exit 1
fi
echo 'PASS: root, share, disk and arbitrary pool paths classified consistently'
