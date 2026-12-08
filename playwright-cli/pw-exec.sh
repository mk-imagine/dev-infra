#!/bin/sh
# Runs one playwright-cli command for the host shim, which calls
#   docker exec <container> pw-exec <args...>
# Records the call for pw-idle-watchdog, and refuses the two commands that would
# close every browser in the container: a Claude Code session's subagents share
# its container, each with its own named browser.
#
# `pw-exec fill-secret <target>` and `pw-exec passkey-answer` are not CLI
# commands: they run pw-fill-secret, which fills the text on stdin, and
# pw-passkey-answer, which hands the passkey answer on stdin to the page, so that
# neither appears on a command line. They must come first; the browser is chosen
# with PLAYWRIGHT_CLI_SESSION, not -s.
set -eu

# docker exec starts this as the image's user, root, without the entrypoint:
# step down the same way the container's main process did.
if [ "$(id -u)" = 0 ] && [ -z "${PW_EXEC_STEPPED:-}" ]; then
  PW_EXEC_STEPPED=1 exec /usr/local/bin/dev-entrypoint "$0" "$@"
fi

case ${1:-} in
  fill-secret) shift; exec pw-fill-secret "$@" ;;
  passkey-answer) shift; exec pw-passkey-answer "$@" ;;
esac

# Identify the command with the CLI's own parser (the parseArgs its entry point
# calls), not a reimplementation: its boolean options take a following "true"
# or "false" as their value, so `--json true close-all` runs close-all while a
# naive scan reads "true" as the command. If the parser cannot be loaded, refuse
# rather than guess.
cli_dir=/usr/local/lib/node_modules/@playwright/cli
if ! cmd=$(node -e '
  const program = require.resolve("playwright-core/lib/tools/cli-client/program", { paths: [process.argv[1]] });
  const args = require(program).parseArgs(process.argv.slice(2));
  process.stdout.write(String((args._ || [])[0] ?? ""));
' -- "$cli_dir" "$@"); then
  echo "pw-exec: could not read the command with playwright-cli's own argument parser, so it was not run." >&2
  exit 2
fi

case $cmd in
  close-all|kill-all)
    echo "playwright-cli $cmd is disabled here: other agents share this container and it would close their browsers too." >&2
    echo "Close only your own browser with: playwright-cli [-s=<name>] close" >&2
    exit 2 ;;
esac

touch /tmp/pw-heartbeat
exec playwright-cli "$@"
