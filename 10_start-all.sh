#!/bin/bash

PROJECTS_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=08_backup_guard.sh
source "$PROJECTS_DIR/08_backup_guard.sh" || exit 1
require_idle guard_deploy
bash "$PROJECTS_DIR/09_backup_control.sh" || exit 1
failed=0

echo "Starting all compose projects..."
echo "================================"
echo ""

for dir in "$PROJECTS_DIR"/*/; do
  project=$(basename "$dir")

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

echo "================================"
echo "All projects processed!"
exit "$failed"
