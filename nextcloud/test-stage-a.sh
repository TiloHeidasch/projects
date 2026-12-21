#!/bin/bash
# shellcheck disable=SC2329
# Run from the Git root on Linux. Docker and its operations API are test doubles.
set -euo pipefail
source 08_backup_guard.sh
source nextcloud/writer/gate.sh
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
gate=$work/gate
mkdir "$gate" "$work/state"
touch "$gate/cron" "$work/state/lock"
reject() { if "$@"; then echo "Unexpected success: $1" >&2; exit 1; fi; }

# Observe scheduling decisions without waiting five minutes or executing PHP.
(
  sleep() { echo "$1" >>"$work/timers"; }
  wait() { builtin wait "$1"; exit 0; }
  run_job() { touch "$work/unexpected-job"; }
  schedule disabled
)
[[ $(<"$work/timers") == infinity && ! -e $work/unexpected-job ]]
# shellcheck disable=SC2016
reject bash -c 'source nextcloud/writer/gate.sh; gate=$1; schedule invalid' _ "$gate"

# Both sides must deny admission if the other holds the same inode.
(
  exec 9>"$work/state/lock"
  flock -n 9
  reject guard_helper "$work"
)
(
  guard_helper "$work"
  exec 9>"$work/state/lock"
  reject flock -n 9
)
touch "$gate/hold"
reject guard_state "$work"
rm "$gate/hold"
echo '{"state":"prepared","owned":true,"paused":true}' >"$work/state/run"
reject guard_state "$work"
echo '{"state":"finished","owned":false,"paused":false}' >"$work/state/run"
guard_state "$work"

mock_processes='PID COMMAND'
docker() {
  case $1 in
    ps) echo running ;;
    exec) printf '%s\n' "$reply" ;;
    top) echo "$mock_processes" ;;
    compose)
      echo "$*" >>"$work/compose"
      if [[ " $* " == *' config '* ]]; then printf '%s\n' "$config_fixture"; fi ;;
    *) return 1 ;;
  esac
}
reply='{"operations":[{"status":"STATUS_INPROGRESS","planId":"other"}]}'
reject backrest_idle
reply='{"operations":[{"status":"STATUS_PENDING","unixTimeStartMs":"10"}]}'
reject backrest_idle
reply='{"code":"internal"}'
reject backrest_idle
reply='{"operations":[{"status":"STATUS_SUCCESS","unixTimeEndMs":"30"},{"status":"STATUS_PENDING","unixTimeStartMs":"4102444800000"}]}'
backrest_idle
mock_processes='55 restic'
reject backrest_idle
config_fixture='{"services":{"backrest":{"volumes":[{"target":"/opt/nc-hooks"}]}}}'
reject protected_build backup --force-recreate
config_fixture='{"services":{"backrest":{"volumes":[{"target":"/backup"}]}}}'
touch "$work/engine"
(
  exec 9<"$work/engine"
  flock -sn 9
  reject lock_engine "$work/engine"
)
(
  lock_engine "$work/engine"
  exec 9<"$work/engine"
  reject flock -sn 9
)
# An operation which appears during build still prevents the up/recreate step.
if (
  guard_state() { return 0; }
  lock_engine() { return 0; }
  protected_up backup --force-recreate
); then exit 1; fi
grep -q ' build' "$work/compose"
reject grep -q ' up ' "$work/compose"
echo 'Stage A standby, lock exclusion and deployment refusal passed'
