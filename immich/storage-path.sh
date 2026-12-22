#!/bin/bash
# Potential aliases on all Unraid pools/disks, including ancestor mounts.
# This is only one part of storage validation; it does not resolve symlinks.
# shellcheck disable=SC2034
watched_path='^(/$|/mnt(/?$|/[^/]+(/?$|/immich-(db-backup|photo)(/|$))))'

# The server gets no arbitrary binds, even read-only: a Docker socket or an
# unrelated host alias could otherwise bypass direct dump-path checks.
allowed_server_mount() {
  case "$1:$2:$3" in
    /mnt/user/immich-photo:/data:true|\
    /mnt/user/appdata/immich/server-cache:/cache:true|\
    /etc/localtime:/etc/localtime:false|\
    /mnt/user/immich-db-backup/.control/gate:/gate:false|\
    /mnt/user/immich-db-backup/.control/server:/ack:true) return 0 ;;
    *) return 1 ;;
  esac
}

# Only these exact container/source/target/mode combinations may touch watched
# paths. In particular the server never receives the dump or its parent.
allowed_watched_mount() {
  case "$1:$2:$3:$4" in
    /immich-immich-server-1:/mnt/user/immich-photo:/data:true|\
    /immich-immich-server-1:/mnt/user/immich-db-backup/.control/gate:/gate:false|\
    /immich-immich-server-1:/mnt/user/immich-db-backup/.control/server:/ack:true|\
    /immich-immich-machine-learning-1:/mnt/user/immich-photo/machine-learning:/cache:true|\
    /immich-immich-machine-learning-1:/mnt/user/immich-db-backup/.control/gate:/gate:false|\
    /immich-immich-machine-learning-1:/mnt/user/immich-db-backup/.control/ml:/ack:true|\
    /immich-database-1:/mnt/user/immich-photo/database/postgres:/var/lib/postgresql/data:true|\
    /immich-immich-backup-helper-1:/mnt/user/immich-db-backup/.control/gate:/gate:true|\
    /immich-immich-backup-helper-1:/mnt/user/immich-db-backup/.control/state:/state:true|\
    /immich-immich-backup-helper-1:/mnt/user/immich-db-backup/.control/server:/server:false|\
    /immich-immich-backup-helper-1:/mnt/user/immich-db-backup/.control/ml:/ml:false|\
    /immich-immich-backup-helper-1:/mnt/user/immich-photo/backups:/native:false|\
    /immich-immich-backup-helper-1:/mnt/user/immich-db-backup/.control/authorization:/run/secrets/immich-header:false|\
    /immich-immich-backup-helper-1:/mnt/user/immich-db-backup/dump:/dump:true|\
    /backup-backrest-1:/mnt/user/immich-db-backup/.control/authorization:/run/secrets/immich-header:false|\
    /backup-backrest-1:/mnt/user:/backup:false) return 0 ;;
    *) return 1 ;;
  esac
}
