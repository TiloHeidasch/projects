#!/bin/bash

echo "Syncing compose projects from Git..."
echo "===================================="
echo ""

cd "$(dirname "$0")" || exit 1
source ./08_backup_guard.sh || exit 1
require_idle guard_deploy

# Git is the single source of truth - discard all local changes
if ! git fetch origin main; then
  echo ""
  echo "✗ Fetch failed. Please check your Git configuration."
  exit 1
fi

require_idle backrest_idle
if git reset --hard origin/main; then
  echo ""
  echo "✓ Sync completed successfully!"
  echo "  Local changes have been overwritten with remote state."
else
  echo ""
  echo "✗ Reset failed. Please check your Git configuration."
  exit 1
fi
