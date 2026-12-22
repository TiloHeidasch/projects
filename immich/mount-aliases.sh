#!/bin/bash
# Read findmnt -rn -o TARGET,SOURCE,FSTYPE from stdin.
# Treat unknown extra mounts of an Unraid share or pool as ambiguous.
check_mount_aliases() {
  awk '
    NF != 3 { bad=1; next }
    {
      target[NR]=$1; source[NR]=$2; type[NR]=$3
      device=$2; sub(/\[.*/, "", device)
      if ($1 ~ /^\/mnt\/[^\/]+$/ && $1!="/mnt/user" && $1!="/mnt/user0" &&
          $3!="fuse.shfs" && $3!="tmpfs") {
        if (device in pool && pool[device]!=$1) bad=1
        pool[device]=$1
      }
    }
    END {
      if (NR==0) bad=1
      for (i=1; i<=NR; i++) {
        device=source[i]; sub(/\[.*/, "", device)
        if (type[i]=="fuse.shfs" && target[i]!="/mnt/user" && target[i]!="/mnt/user0") bad=1
        if (device in pool && target[i]!=pool[device]) bad=1
        if (source[i] ~ /\[.*immich-(photo|db-backup)(\/|\]|$)/) bad=1
      }
      exit bad ? 1 : 0
    }'
}
