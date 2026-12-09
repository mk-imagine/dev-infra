#!/bin/sh
# The container's main process. Exits once no pw-exec call has arrived for
# PW_IDLE_TIMEOUT seconds (default two hours, longer than the CLI's own one-hour
# idle close of a headless browser). The host shim runs every container with
# --rm, so exiting removes it. This is the cleanup path when the session's
# SessionEnd hook never runs: a crash, a kill -9, Docker restarting.
set -eu

timeout=${PW_IDLE_TIMEOUT:-7200}
interval=${PW_IDLE_INTERVAL:-60}

touch /tmp/pw-heartbeat
while :; do
  sleep "$interval"
  idle=$(( $(date +%s) - $(stat -c %Y /tmp/pw-heartbeat) ))
  if [ "$idle" -ge "$timeout" ]; then
    echo "pw-idle-watchdog: no playwright-cli call for ${idle}s, exiting" >&2
    exit 0
  fi
done
