#!/bin/sh
# Runs one playwright-cli command for the host shim, which calls
#   docker exec <container> pw-exec <args...>
# Records the call for pw-idle-watchdog, and refuses the two commands that would
# close every browser in the container: a Claude Code session's subagents share
# its container, each with its own named browser.
set -eu

# Find the command: the first argument that is not an option or an option's value.
skip=0
cmd=
for arg in "$@"; do
  if [ "$skip" = 1 ]; then skip=0; continue; fi
  case $arg in
    -s|--session|--config) skip=1 ;;
    -*) ;;
    *) cmd=$arg; break ;;
  esac
done

case $cmd in
  close-all|kill-all)
    echo "playwright-cli $cmd is disabled here: other agents share this container and it would close their browsers too." >&2
    echo "Close only your own browser with: playwright-cli [-s=<name>] close" >&2
    exit 2 ;;
esac

touch /tmp/pw-heartbeat
exec playwright-cli "$@"
