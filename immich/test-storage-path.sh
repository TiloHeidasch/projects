#!/bin/bash
# Checks the common path classifier; it does not prove symlink safety.
set -euo pipefail
# shellcheck source=immich/storage-path.sh
source "$(dirname "$0")/storage-path.sh"
for path in / /mnt /mnt/ /mnt/user /mnt/user/immich-photo /mnt/disk4/immich-photo/upload /mnt/pool2/immich-backup/dump; do
  grep -Eq "$watched_path" <<<"$path"
  jq -en --arg pattern "$watched_path" --arg path "$path" '$path|test($pattern)' >/dev/null
done
for path in /mnt/user/appdata /mnt/user/immich-photographs /var/lib/docker; do
  if grep -Eq "$watched_path" <<<"$path"; then echo 'Unexpected path match' >&2; exit 1; fi
  if jq -en --arg pattern "$watched_path" --arg path "$path" '$path|test($pattern)' >/dev/null; then exit 1; fi
done
echo 'PASS: root, share, disk and arbitrary pool paths classified consistently'
