#!/bin/bash
set -euo pipefail
umask 077

# Run before either stack. Never repair an existing network or change old ACLs.
if ! docker network inspect backup_control >/dev/null 2>&1; then
  docker network create --driver bridge --internal backup_control >/dev/null
fi
docker network inspect backup_control | jq -e '
  length == 1 and .[0].Internal and .[0].Driver == "bridge" and
  all(.[0].Containers[]?; .Name == "backup-backrest-1" or .Name == "nextcloud-nextcloud-backup-helper-1")
' >/dev/null

root=/mnt/user/nextcloud
[[ -d $root/config && -d $root/data && ! -L $root ]]
for option in shareExport shareExportNFS; do
  grep -qx "${option}=\"-\"" < <(tr -d '\r' </boot/config/shares/nextcloud.cfg)
done
for dir in "$root/.backup-control" "$root/.backup-control/state" "$root/db-backup"; do
  if [[ ! -e $dir ]]; then
    install -d -m 0700 -o 33 -g 33 "$dir"
  fi
  [[ ! -L $dir && -d $dir && $(stat -c %u:%g:%a "$dir") == 33:33:700 ]]
done
header=$root/.backup-control/authorization
if [[ ! -e $header && ! -L $header ]]; then
  tmp=$(mktemp "$root/.backup-control/.header.XXXXXXXX")
  trap 'rm -f "$tmp"' EXIT
  { printf 'Authorization: Bearer '; openssl rand -hex 32; } >"$tmp"
  chown 33:33 "$tmp"
  chmod 0400 "$tmp"
  mv -nT "$tmp" "$header"
fi
[[ -f $header && ! -L $header && $(stat -c %u:%g:%a "$header") == 33:33:400 ]]
[[ $(wc -c <"$header") == 87 ]]
grep -qxE 'Authorization: Bearer [a-f0-9]{64}' "$header"
