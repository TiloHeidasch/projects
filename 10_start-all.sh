#!/bin/bash

PROJECTS_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=08_backup_guard.sh
source "$PROJECTS_DIR/08_backup_guard.sh" || exit 1
require_idle guard_deploy
base=/mnt/user/nextcloud/.backup-control
stage_a=false
# Only the approved initial migration on mini. Never schedule a maintenance
# cycle on a later boot, routine update, or an unconfigured installation.
if [[ ! -e $base/state/stage-a-installed && -f $PROJECTS_DIR/nextcloud/.env && -f $PROJECTS_DIR/backup/.env ]] &&
   (( $(date +%s) >= 1797892200 && $(date +%s) < 1797895800 )); then
  stage_a=true
  docker inspect nextcloud-nextcloud-1 backup-backrest-1 >/dev/null || exit 1
fi
bash "$PROJECTS_DIR/09_backup_control.sh" || exit 1
if [[ ! /proc/$$/fd/199 -ef $base/state/lock ]]; then require_idle guard_helper "$base"; fi
if $stage_a; then
  # All image permission checks must succeed before changing the first service.
  protected_build "$PROJECTS_DIR/nextcloud" || exit 1
  protected_build "$PROJECTS_DIR/backup" || exit 1
  (( $(date +%s) < 1797894900 )) || exit 1
fi
failed=0

echo "Starting all compose projects..."
echo "================================"
echo ""

for dir in "$PROJECTS_DIR"/*/; do
  project=$(basename "$dir")
  if $stage_a && [[ $project != backup && $project != nextcloud ]]; then continue; fi

  if [ ! -f "$dir/compose.yaml" ]; then
    echo "⚠ Skipping $project (no compose.yaml found)"
    continue
  fi

  echo "▶ Starting $project..."

  # Before up: capture current container start times
  OLD_TIMES=""
  if [ -d "$dir" ]; then
    OLD_TIMES=$(docker compose -f "$dir/compose.yaml" -f "$dir/compose.override.yaml" ps -q 2>/dev/null | xargs -r docker inspect --format='{{.State.StartedAt}}' 2>/dev/null | sort)
  fi

  if [[ $project == backup || $project == nextcloud ]]; then
    require_idle backrest_idle
    protected_up "$dir" || exit 1
    started=true
  elif docker compose -f "$dir/compose.yaml" -f "$dir/compose.override.yaml" up -d --pull always --build --remove-orphans; then
    started=true
  else
    started=false
  fi
  if $started; then
    echo "✓ $project started successfully"

    # After up: capture new container start times
    NEW_TIMES=$(docker compose -f "$dir/compose.yaml" -f "$dir/compose.override.yaml" ps -q 2>/dev/null | xargs -r docker inspect --format='{{.State.StartedAt}}' 2>/dev/null | sort)

    # If containers changed or started_at doesn't exist, update it
    if [ "$OLD_TIMES" != "$NEW_TIMES" ] || [ ! -f "$dir/started_at" ]; then
      # Get the latest (most recent) container start time
      LATEST_START=$(echo "$NEW_TIMES" | tail -1)
      if [ -n "$LATEST_START" ]; then
        # Convert to ISO-8601 with timezone (e.g., 2026-05-15T18:28:06+02:00)
        FORMATTED=$(date -d "$LATEST_START" -Iseconds 2>/dev/null)
        if [ -n "$FORMATTED" ]; then
          echo "$FORMATTED" > "$dir/started_at"
        fi
      fi
    fi
  else
    echo "✗ $project failed to start"
    failed=1
  fi

  echo ""
done

if $stage_a; then
  (( $(date +%s) < 1797895200 )) || { echo 'Too late for the stage A acceptance test' >&2; exit 1; }
  require_idle lock_engine "$base/restic.lock"
  require_idle backrest_idle
  require_idle guard_state "$base"
  helper=nextcloud-nextcloud-backup-helper-1
  docker exec backup-backrest-1 bash /opt/nc-hooks/nextcloud.sh status | jq -se 'length==1 and .[0].maintenance==false and .[0].error==null' >/dev/null || exit 1
  docker exec "$helper" bash /opt/helper/acceptance.sh || exit 1
  exec 197<&-
  /usr/local/emhttp/webGui/scripts/notify -e 'Nextcloud Backup' -s 'Stufe A: Testmeldung' -d 'Schreibsperre und Wiederaufnahme geprüft. Cron bleibt deaktiviert.' -i normal || exit 1
  touch "$base/state/stage-a-installed" || exit 1
fi
echo "================================"
echo "All projects processed!"
exit "$failed"
