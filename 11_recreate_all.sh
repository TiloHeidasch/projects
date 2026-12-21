#!/usr/bin/env bash
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR" || exit 2
bash "$SCRIPT_DIR/09_backup_control.sh" || exit 1

for dir in "$SCRIPT_DIR"/*/; do
  project=$(basename "$dir")

  if [ ! -f "$dir/compose.yaml" ]; then
    echo "⚠ Skipping $project (no compose.yaml found)"
    continue
  fi

  echo "▶ Recreating $project..."
  if docker compose -f "$dir/compose.yaml" -f "$dir/compose.override.yaml" up -d --build --force-recreate --remove-orphans; then
    echo "✓ $project recreated"
  else
    echo "✗ $project failed"
  fi

  echo ""
done

echo "================================"
echo "All projects processed!"
