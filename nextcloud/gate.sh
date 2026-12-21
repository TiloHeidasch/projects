#!/bin/bash
# Only the helper can modify /gate. All other participants open locks read-only.
set -euo pipefail
gate=/gate
cd /var/www/html

open_gate() {
  [[ -r $gate/writers && -x $gate && ! -e $gate/hold ]]
}

enter() {
  exec 8<"$gate/writers"
  flock -sn 8 && open_gate
}

run_job() {
  exec 6<"$gate/job"
  flock -n 6 || return 75
  enter || return 75
  nice -n 15 php -f /var/www/html/cron.php
}

schedule() {
  exec 7<"$gate/cron"
  flock -n 7
  # Bash defers the trap while a foreground job is running. An idle timer is
  # interruptible, so stopping the stack need not wait for the next time slot.
  trap 'exit 0' TERM INT WINCH
  while :; do
    # Wait for the next five-minute boundary; never replay missed slots.
    sleep "$((300 - $(date +%s) % 300))" 7<&- &
    wait "$!"
    (run_job) >/dev/null 2>&1 || {
      rc=$?
      if [[ $rc != 75 ]]; then echo 'Nextcloud cron failed' >&2; exit 1; fi
    }
  done
}

web() {
  exec 7<"$gate/web"
  flock -n 7
  local first=true pid='' draining=false
  trap 'if [[ -n $pid ]]; then $draining || kill -WINCH "$pid" 2>/dev/null || :; wait "$pid" || :; fi; exit 0' TERM INT WINCH
  while :; do
    if ! enter; then exec 8<&-; sleep 1; continue; fi
    # Prefork signals its process group on shutdown. Isolate it from the supervisor.
    # Run the official initializer once per container start, not on each resume.
    if $first; then
      setsid /entrypoint.sh apache2-foreground -c 'GracefulShutdownTimeout 0' &
    else
      setsid apache2-foreground -c 'GracefulShutdownTimeout 0' &
    fi
    pid=$!
    draining=false
    while kill -0 "$pid" 2>/dev/null; do
      if ! open_gate && [[ -r /var/run/apache2/apache2.pid ]] &&
         [[ $(</var/run/apache2/apache2.pid) == "$pid" ]]; then
        # WINCH stops acceptance, then the prefork parent waits for all children.
        kill -WINCH "$pid"
        draining=true
        break
      fi
      sleep 1
    done
    wait "$pid"
    pid=''
    $draining || exit 1
    first=false
    exec 8<&-
  done
}

case ${1:-} in
  web) web ;;
  cron) schedule ;;
  job) run_job ;;
  occ) shift; enter || exit 75; exec php /var/www/html/occ "$@" ;;
  health-web) [[ -s $gate/hold ]] || curl -q -fsS --max-time 7 http://localhost/status.php >/dev/null ;;
  health-cron) [[ -r $gate/cron ]] && ! flock -n "$gate/cron" true ;;
  *) exit 64 ;;
esac
