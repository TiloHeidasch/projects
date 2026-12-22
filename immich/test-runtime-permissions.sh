#!/bin/bash
# Permission fixture only. It does not replace image or container UID tests.
set -euo pipefail
[[ $(hostname) == immich-offline-lab && $EUID == 0 && ! -d /mnt/user ]]
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
chown 999:999 "$work"
chmod 0700 "$work"
install -d -m 0700 -o 999 -g 999 "$work"/{gate,state,dump}
install -m 0400 -o 999 -g 999 /dev/null "$work/authorization"
# shellcheck disable=SC2016
gosu 999:999 bash -ec 'test -r "$1/authorization"
  for dir in gate state dump; do touch "$1/$dir/probe"; done' _ "$work"
gosu 998:998 true
if gosu 998:998 test -r "$work/authorization"; then
  echo 'Unexpected access by another UID' >&2
  exit 1
fi
echo 'PASS synthetic helper directories and secret permissions under UID 999'
