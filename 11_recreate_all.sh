#!/usr/bin/env bash
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR" || exit 2
source ./08_backup_guard.sh || exit 1
require_idle guard_deploy
bash "$SCRIPT_DIR/09_backup_control.sh" || exit 1
immich_ready=true
timeout 30 bash "$SCRIPT_DIR/immich/preflight.sh" || immich_ready=false
failed=0
if ! $immich_ready; then failed=1; fi

for dir in "$SCRIPT_DIR"/*/; do
  project=$(basename "$dir")

  if [ ! -f "$dir/compose.yaml" ]; then
    echo "⚠ Skipping $project (no compose.yaml found)"
    continue
  fi

  echo "▶ Recreating $project..."
  if [[ $project == backup || $project == nextcloud || $project == immich ]]; then
    require_idle backrest_idle
    if protected_up_with_fallback "$dir" --force-recreate; then
      echo "✓ $project recreated"
    elif [[ $project == immich ]]; then
      echo "✗ $project failed to recreate"
      failed=1
    else
      exit 1
    fi
  elif docker compose -f "$dir/compose.yaml" -f "$dir/compose.override.yaml" up -d --force-recreate --remove-orphans; then
    echo "✓ $project recreated"
  else
    echo "✗ $project failed"
    failed=1
  fi

  echo ""
done

echo "================================"
echo "All projects processed!"
exit "$failed"
