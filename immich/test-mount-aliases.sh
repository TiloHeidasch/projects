#!/bin/bash
set -euo pipefail
# shellcheck source=immich/mount-aliases.sh
source "$(dirname "$0")/mount-aliases.sh"
fixture='/mnt/user shfs fuse.shfs
/mnt/user0 shfs fuse.shfs
/mnt/disk1 /dev/md1p1 xfs
/mnt/cache /dev/nvme0n1p1 btrfs
/var/lib/docker/overlay2/example overlay overlay'
check_mount_aliases <<<"$fixture"
for mount in \
  '/srv/photos shfs[/immich-photo] fuse.shfs' \
  '/srv/backup /dev/md1p1[/immich-db-backup] xfs' \
  '/srv/unknown /dev/nvme0n1p1[/] btrfs' \
  '/srv/all shfs[/] fuse.shfs'; do
  if check_mount_aliases <<<"$fixture"$'\n'"$mount"; then
    echo 'Unexpectedly accepted a storage alias' >&2
    exit 1
  fi
done
echo 'PASS: Unraid share and pool alias fixtures fail closed'
