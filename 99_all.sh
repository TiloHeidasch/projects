#!/usr/bin/env bash
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR" || exit 2

declare -A results=()

run_step() {
  local name="$1"
  local script="$2"
  if bash "$script"; then
    results["$name"]="OK"
  elif [[ $? == 1 && $name == 02_sync-env ]]; then
    # helper_sync_env.sh reserves 1 for an environment update.
    results["$name"]="UPDATED"
  else
    results["$name"]="FAILED"
  fi
}

echo "=== Running 00_sync.sh ==="
run_step "00_sync" "00_sync.sh"
if [[ ${results[00_sync]} == OK ]]; then
  echo "=== Running 02_sync-env.sh ==="
  run_step "02_sync-env" "02_sync-env.sh"
  echo "=== Running 10_start-all.sh ==="
  run_step "10_start-all" "10_start-all.sh"
  echo "=== Running 15_image-prune.sh ==="
  run_step "15_image-prune" "15_image_prune.sh"
fi
echo ""

echo "================================"
echo "=== Summary ==="
for step in "00_sync" "02_sync-env" "10_start-all" "15_image-prune"; do
  printf "%-20s %s\n" "$step:" "${results[$step]:-SKIPPED}"
done

for status in "${results[@]}"; do
  [[ "$status" == "FAILED" ]] && exit 1
done
exit 0
