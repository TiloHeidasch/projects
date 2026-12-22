#!/bin/bash
# Immich v4.0.1, BullMQ 6.7.12. Never operate on arbitrary Redis keys.
queues=(backgroundTask backupDatabase duplicateDetection editor faceDetection
  facialRecognition integrityCheck library metadataExtraction migration
  notifications ocr search sidecar smartSearch storageTemplateMigration
  thumbnailGeneration videoConversion workflow)

broker() { timeout 5 redis-cli -e --raw -h broker "$@"; }

workers_ready() {
  local workers actual
  workers=$(broker CLIENT LIST | grep -c 'name=immich_bull:.*:w:microservices') || return 1
  [[ $workers == "${#queues[@]}" ]] || return 1
  actual=$(broker --scan --pattern 'immich_bull:*:meta' | LC_ALL=C sort) || return 1
  [[ $actual == "$(printf 'immich_bull:%s:meta\n' "${queues[@]}" | LC_ALL=C sort)" ]]
}

native_idle() {
  local dir=$1
  [[ -r $dir/.immich && -x $dir ]] || return 1
  local parts=("$dir"/*.tmp)
  [[ ! -e ${parts[0]:-/nonexistent} ]] &&
    [[ $(broker LLEN immich_bull:backupDatabase:active) == 0 ]] &&
    [[ $(broker LLEN immich_bull:backupDatabase:wait) == 0 ]]
}

queues_idle() {
  local name
  for name in "${queues[@]}"; do
    [[ $(broker LLEN "immich_bull:$name:active") == 0 ]] || return 1
  done
}

# Extract the installed package's fully expanded script, not a home-grown
# implementation of its queue/marker semantics. Abort on dependency drift.
extract_pause() {
  local file=$1
  echo "b7a782bdac11e7cb6c2a6494267b69fef8b22253927e6c8960d6b774adb79c79  $file" | sha256sum -c - >/dev/null || return 1
  # shellcheck disable=SC2016
  sed -n '/^const content = `/,$ { /^`;/q; s/^const content = `//; p; }' "$file"
}

set_queue() {
  local key="immich_bull:$1" mode=$2 from=wait to=paused
  if [[ $mode == resumed ]]; then from=paused; to='wait'; fi
  [[ $(broker --eval /opt/immich/pause.lua "$key:$from" "$key:$to" "$key:meta" \
    "$key:prioritized" "$key:events" "$key:delayed" "$key:marker" , "$mode" 1) == 0 ]]
}

pause_queues() {
  local name
  : "${run:?}" "${ack:?}"
  workers_ready || return 1
  for name in "${queues[@]}"; do
    [[ $(broker HEXISTS "immich_bull:$name:meta" paused) == 0 ]] || return 1
  done
  for name in "${queues[@]}"; do
    # Do not release an ambiguous transition on restart.
    printf '%s\n' "$run" >"$ack/pending" || return 1
    sync "$ack" || return 1
    set_queue "$name" paused || return 1
    mv "$ack/pending" "$ack/$name" && sync "$ack" || return 1
  done
}

resume_queues() {
  local name
  [[ ! -e $ack/pending ]] || return 1
  for name in "${queues[@]}"; do
    [[ -e $ack/$name ]] || continue
    [[ $(<"$ack/$name") == "$run" ]] || return 1
    set_queue "$name" resumed && rm "$ack/$name" || return 1
  done
}
