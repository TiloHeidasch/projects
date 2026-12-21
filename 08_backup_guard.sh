#!/bin/bash
# Source from GitOps entrypoints. Keep descriptors open until the caller exits.
backrest_idle() {
  local listing processes
  listing=$(docker ps -a --filter 'name=^/backup-backrest-1$' --format '{{.State}}') || return 1
  case $listing in
    ''|created|exited) return 0 ;;
    running) ;;
    *) return 1 ;;
  esac
  # An explicit empty selector means all plans, including manual operations.
  # No lastN: a long upload must not fall out of the result window.
  (
    set -o pipefail
    docker exec backup-backrest-1 curl -q -fsS --noproxy '*' --max-time 15 \
      -H 'Content-Type: application/json' -d '{"selector":{}}' \
      http://localhost:9898/v1.Backrest/GetOperations |
      jq -se 'length==1 and (.[0].operations | type=="array" and length>0 and all(.[];
        if .status=="STATUS_PENDING" then (.unixTimeStartMs|tonumber)>((now+1800)*1000)
        else (.status | IN("STATUS_SUCCESS","STATUS_ERROR","STATUS_WARNING",
          "STATUS_USER_CANCELLED","STATUS_SYSTEM_CANCELLED")) and (.unixTimeEndMs|tonumber)>0 end))' >/dev/null
  ) || return 1
  processes=$(docker top backup-backrest-1 -eo pid,comm) || return 1
  [[ -n $processes ]] && ! grep -Eq '[[:space:]](restic|rustic|ssh|sftp)$' <<<"$processes"
}

guard_state() {
  local base=$1
  [[ ! -e $base/gate/hold && ! -e $base/state/alarm ]] || return 1
  if [[ -e $base/state/run ]]; then
    jq -se 'length==1 and (.[0] | (.state=="finished" or .state=="failed") and
      .owned==false and .paused==false)' "$base/state/run" >/dev/null || return 1
  fi
}

guard_helper() {
  local base=$1
  if [[ -d $base/state ]]; then
    [[ -f $base/state/lock && ! -L $base/state/lock ]] || return 1
    exec 199<"$base/state/lock" || return 1
    flock -n 199 || return 1
  fi
  guard_state "$base"
}

guard_deploy() {
  exec 198>/run/nextcloud-gitops.lock || return 1
  flock -n 198 || return 1
  guard_helper /mnt/user/nextcloud/.backup-control && backrest_idle
}

# Pull/build can be slow. Re-read status after that work, immediately before
# replacing either side. Never try to pull the locally built helper images.
lock_engine() {
  exec 197<"$1" || return 1
  flock -n 197
}

protected_build() {
  local dir=$1
  shift
  local compose=(docker compose -f "$dir/compose.yaml" -f "$dir/compose.override.yaml")
  # Include plugin overrides; fail before replacing containers if a mount hides
  # any script or its parent. Never print the resolved service environments.
  (
    set -o pipefail
    "${compose[@]}" config --format json | jq -e '
      .services | with_entries(select(.key|IN("nextcloud","nextcloud-cron","nextcloud-backup-helper","backrest"))) |
      length>0 and all(.[]; all(.volumes[]?; .target as $t |
        $t!="/" and ($t|test("^/(opt|usr|bin)(/|$)")|not))) and
      (if has("nextcloud") then .nextcloud.image==.["nextcloud-cron"].image and
        .["nextcloud-cron"].user=="33:33" and .["nextcloud-backup-helper"].user=="33:33"
       else has("backrest") end)' >/dev/null
  ) || return 1
  if [[ $# == 0 ]]; then
    if [[ ${stage_a:-false} != true ]]; then
      if [[ ${dir%/} == */nextcloud ]]; then
        "${compose[@]}" pull cloudflared broker database collabora || return 1
      else
        "${compose[@]}" pull --ignore-buildable || return 1
      fi
    fi
    "${compose[@]}" build --pull || return 1
  else
    "${compose[@]}" build || return 1
  fi
}

protected_up() {
  local dir=$1 revision
  shift
  if [[ ${dir%/} == */nextcloud ]]; then
    revision=$(sha256sum "$dir/writer/gate.sh") || return 1
    export NC_GATE_REVISION=${revision%% *}
  fi
  local compose=(docker compose -f "$dir/compose.yaml" -f "$dir/compose.override.yaml")
  local targets=()
  if [[ ${stage_a:-false} == true ]]; then
    if [[ ${dir%/} == */nextcloud ]]; then
      targets=(--no-deps nextcloud nextcloud-cron nextcloud-backup-helper)
    else
      targets=(--no-deps backrest)
    fi
  else
    protected_build "$dir" "$@" || return 1
  fi
  (
    # Hold only for the critical switch, not image builds or unrelated stacks.
    require_idle lock_engine /mnt/user/nextcloud/.backup-control/restic.lock
    require_idle guard_state /mnt/user/nextcloud/.backup-control
    require_idle backrest_idle
    if [[ ${stage_a:-false} == true ]]; then
      "${compose[@]}" up -d --pull never --no-build --wait --wait-timeout 180 "${targets[@]}"
    else
      "${compose[@]}" up -d --pull never --no-build --remove-orphans --wait --wait-timeout 180 "$@"
    fi
  )
}

require_idle() {
  if ! "$@"; then
    echo 'GitOps stopped: deployment lock, unresolved Nextcloud state, active/imminent Backrest job or failed status check.' >&2
    exit 1
  fi
}
