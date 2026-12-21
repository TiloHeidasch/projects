#!/bin/bash
# Backrest's configured binary. Keep the shared descriptor across exec so the
# engine and the GitOps exclusive lock can never overlap. No argument logging.
set -eu
if [[ ${1:-} != version && ${1:-} != --version ]]; then
  exec 9</run/backup-deploy.lock
  flock -sn 9 || { echo 'GitOps deployment in progress' >&2; exit 75; }
fi
exec /bin/restic "$@"
