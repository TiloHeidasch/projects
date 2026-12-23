#!/bin/bash
set -euo pipefail
umask 022
# shellcheck source=immich/control/queues.sh
source /opt/immich/queues.sh
role=${1:?}
[[ $role == server || $role == ml ]]
request=/gate/$role.request
ack=/ack
child='' proxy='' run=''
old_listeners=()

health() {
  if [[ -s $request && -s $ack/drained && $(<"$request") == "$(<"$ack/drained")" ]]; then
    [[ ! -e $ack/blocked ]]; return
  fi
  if [[ $role == server ]]; then
    immich-healthcheck && workers_ready
  else
    python3 healthcheck.py
  fi
}
if [[ ${2:-} == health ]]; then health; exit; fi

requested() { [[ -s $request && $(<"$request") == "$run" ]]; }
blocked() {
  echo 'ALERT Immich: unresolved writer ownership' >&2
  touch "$ack/blocked"
  exit 1
}

listen() {
  # Only the local relay is externally reachable. HTTP soft-stop closes the
  # listener; hard-stop-after then cuts remaining connections (WebSockets)
  # so clients reconnect once the new listener is up.
  haproxy -db -f /opt/immich/ingress.cfg & proxy=$!
}

drain_http() {
  local pid
  kill -USR1 "$proxy" || return 1
  old_listeners+=("$proxy")
  proxy=''
  for pid in "${old_listeners[@]}"; do
    while kill -0 "$pid" 2>/dev/null; do requested || return 1; sleep 1; done
    wait "$pid" || return 1
  done
  old_listeners=()
}

drain_server() {
  native_idle /data/backups || return 1
  drain_http || return 1
  native_idle /data/backups && pause_queues || return 1
  while ! queues_idle; do requested || return 1; sleep 1; done
  local name
  for name in "${queues[@]}"; do
    [[ $(broker HEXISTS "immich_bull:$name:meta" paused) == 1 ]] || return 1
  done
  workers_ready && native_idle /data/backups && requested
}

stop_tree() {
  local rc=0
  # start.sh execs Node; the API fork, microservices thread and media tools
  # inherit the session. Require the entire group to disappear before ACK.
  kill -TERM -- "-$child" || return 1
  wait "$child" || rc=$?
  [[ $rc == 0 || $rc == 143 ]] || return 1
  while kill -0 -- "-$child" 2>/dev/null; do sleep 1; done
  child=''
}

trap 'if [[ -n $proxy ]]; then kill -USR1 "$proxy" || :; fi; if [[ -n $child ]]; then stop_tree || :; fi; exit 0' TERM INT
exec 7<"/gate/$role.lease"
flock -n 7
[[ ! -e $ack/blocked && ! -e $ack/pending ]] || blocked
while :; do
  while [[ -e $request ]]; do sleep 1; done
  exec 8<"/gate/$role.lock"
  if ! flock -sn 8 || [[ -e $request ]]; then exec 8<&-; sleep 1; continue; fi
  if [[ -s $ack/run ]]; then
    run=$(<"$ack/run")
    if [[ $role == server ]]; then resume_queues || blocked; fi
    rm -f "$ack/run" "$ack/drained" "$ack/refused"
  fi
  if [[ $role == server ]]; then
    IMMICH_HOST=127.0.0.1 IMMICH_PORT=2284 setsid start.sh & child=$!
    listen
  else
    setsid python -m immich_ml & child=$!
  fi
  while :; do
    kill -0 "$child" 2>/dev/null || exit 1
    if [[ $role == server ]]; then kill -0 "$proxy" 2>/dev/null || exit 1; fi
    if [[ ! -s $request ]]; then sleep 1; continue; fi
    run=$(<"$request")
    [[ $run =~ ^[1-9][0-9]{0,18}-[0-9]{13}$ ]] || blocked
    printf '%s\n' "$run" >"$ack/run"
    sync "$ack/run"
    if [[ $role == server ]] && ! drain_server; then
      resume_queues || blocked
      printf '%s\n' "$run" >"$ack/refused"
      while requested; do sleep 1; done
      [[ -n $proxy ]] || listen
      rm -f "$ack/run" "$ack/refused"
      continue
    fi
    stop_tree || blocked
    if [[ $role == server ]]; then resume_queues || blocked; fi
    printf '%s\n' "$run" >"$ack/drained"
    sync "$ack/drained"
    exec 8<&-
    break
  done
done
