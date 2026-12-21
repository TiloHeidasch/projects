#!/usr/bin/env bash
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR" || exit 2
source ./08_backup_guard.sh || exit 1
require_idle guard_deploy
bash "$SCRIPT_DIR/09_backup_control.sh" || exit 1
failed=0

for dir in "$SCRIPT_DIR"/*/; do
  project=$(basename "$dir")

  if [ ! -f "$dir/compose.yaml" ]; then
    echo "⚠ Skipping $project (no compose.yaml found)"
    continue
  fi

  echo "▶ Recreating $project..."
  if [[ $project == backup || $project == nextcloud ]]; then
    require_idle backrest_idle
    protected_up "$dir" --force-recreate || exit 1
    echo "✓ $project recreated"
  elif docker compose -f "$dir/compose.yaml" -f "$dir/compose.override.yaml" up -d --build --force-recreate --remove-orphans; then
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
