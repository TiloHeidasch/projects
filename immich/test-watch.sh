#!/bin/bash
# Isolated watchdog regression test; never contacts Docker or Unraid.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/immich-watch.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir -p "$work"/{bin,control/state,control/gate,control/server,control/ml}
sed -e "s|/mnt/user/appdata/immich/backup-control|$work/control|" \
    -e "s|/run/immich-backup-alert|$work/last|" \
    -e "s|/usr/local/emhttp/webGui/scripts/notify|$work/bin/notify|" \
    "$repo/immich/watch.sh" >"$work/watch.sh"
cat >"$work/bin/stat" <<'MOCK'
#!/bin/bash
shift 2
if [[ $(uname) == Darwin ]]; then /usr/bin/stat -f %m "$1"; else /usr/bin/stat -c %Y "$1"; fi
MOCK
cat >"$work/bin/timeout" <<'MOCK'
#!/bin/bash
shift
exec "$@"
MOCK
cat >"$work/bin/docker" <<'MOCK'
#!/bin/bash
[[ ${DOCKER_HEALTH:-healthy} != unreachable ]] || exit 1
printf '%s\n' "${DOCKER_HEALTH:-healthy}"
MOCK
cat >"$work/bin/logger" <<'MOCK'
#!/bin/bash
printf '%s\n' "$*" >>"$WATCH_LOG"
MOCK
cat >"$work/bin/notify" <<'MOCK'
#!/bin/bash
printf '%s\n' "$*" >>"$WATCH_NOTIFY"
MOCK
chmod +x "$work/bin/"*
export PATH="$work/bin:$PATH" WATCH_LOG="$work/log" WATCH_NOTIFY="$work/notify"
run_watch() { bash "$work/watch.sh"; }
expect_quiet() { [[ ! -e $WATCH_NOTIFY ]] || { echo "Unexpected alarm: $*" >&2; exit 1; }; }
expect_alarm() { grep -Fq "$1" "$WATCH_NOTIFY" && grep -Fq "$1" "$WATCH_LOG" || { echo "Missing alarm: $1" >&2; exit 1; }; }
clear_alarm() { rm -f "$work/last" "$work/last-causes" "$WATCH_NOTIFY" "$WATCH_LOG"; }

printf '%s\n' '10980-1766542500000' >"$work/control/gate/hold"
run_watch
expect_quiet 'normal start, no heartbeat yet'
touch -t 200001010000 "$work/control/state/heartbeat"
run_watch
expect_quiet 'normal start, old heartbeat from previous run'
export DOCKER_HEALTH=unhealthy
run_watch
expect_alarm 'Helper nicht healthy (unhealthy)'
expect_alarm 'Lauf-ID: 10980-1766542500000'
clear_alarm
export DOCKER_HEALTH=unreachable
run_watch
expect_alarm 'Helper nicht healthy (nicht erreichbar)'
clear_alarm
export DOCKER_HEALTH=healthy
touch -t 200001010000 "$work/control/gate/hold"
run_watch
expect_alarm 'Heartbeat veraltet'
clear_alarm
rm "$work/control/state/heartbeat"
run_watch
expect_alarm 'Heartbeat fehlt'
clear_alarm
touch "$work/control/state/heartbeat" "$work/control/state/alarm" "$work/control/server/blocked" "$work/control/ml/blocked"
run_watch
expect_alarm 'Helper-Alarm'
expect_alarm 'Server-Worker blockiert'
expect_alarm 'ML-Worker blockiert'
clear_alarm
rm "$work/control/state/alarm" "$work/control/server/blocked" "$work/control/ml/blocked"
run_watch
expect_quiet 'fresh heartbeat and healthy helper'
rm "$work/control/gate/hold"
printf '%s\n' '{"runId":"10980-1766542500000"}' >"$work/control/state/run"
touch "$work/control/server/blocked"
run_watch
expect_alarm 'Letzte bekannte Lauf-ID: 10980-1766542500000'
rm "$WATCH_NOTIFY" "$WATCH_LOG"
run_watch
expect_quiet 'same cause is rate-limited'
touch "$work/control/ml/blocked"
run_watch
expect_alarm 'ML-Worker blockiert'
expect_alarm 'Server-Worker blockiert'
rm "$WATCH_NOTIFY" "$WATCH_LOG" "$work/control/ml/blocked"
run_watch
expect_quiet 'disappearing cause is not a new alarm'
touch "$work/control/ml/blocked"
run_watch
expect_alarm 'ML-Worker blockiert'
rm "$WATCH_NOTIFY" "$WATCH_LOG"
touch -t 200001010000 "$work/last"
run_watch
expect_alarm 'ML-Worker blockiert'
echo 'PASS: start grace, helper failures, specific alarms and new-cause throttling'
