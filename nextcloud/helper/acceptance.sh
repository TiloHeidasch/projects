#!/bin/bash
# One supervised migration test. No HTTP route or simulated snapshot event.
set -euo pipefail
# shellcheck source=nextcloud/helper/backup.sh
source /opt/helper/backup.sh
started=$(date +%s)
(( started >= 1797892200 && started < 1797895200 ))
[[ ! -e /state/stage-a-installed && ! -e /state/alarm && ! -e /gate/hold ]]
load_run
[[ $phase == idle || $phase == failed || $phase == finished ]]
started=$(date +%s)
id=acceptance-$started
start_pending() {
  local rc=0
  flock -n -E 75 /state/lock true || rc=$?
  [[ $rc == 75 && $SECONDS -lt 90 ]]
}
start_pending
writers_supported
lease_held writers
[[ $(maintenance) == false && $(sql 'SELECT 1') == 1 ]]
preflight
echo 'Stage A: host/worker, web and cron locks held; database and disk preflight OK'
save acquiring
trap rollback EXIT
pause_and_drain
[[ $(maintenance) == false ]]
if curl -q -s --max-time 3 --noproxy '*' http://nextcloud/status.php >/dev/null; then exit 1; fi
save enabling
uncertain=true
occ maintenance:mode --on >/dev/null
[[ $(maintenance) == true ]]
stamp=$(fingerprint)
[[ -n $stamp ]]
owned=true uncertain=false
save validating
assert_pause
echo 'Stage A: Apache drained, exclusive lock held, maintenance confirmed'
trap - EXIT
save releasing
if ! release; then save blocked recovery_required; exit 1; fi
save finished
echo 'Stage A: own maintenance lifted, HTTP available'
