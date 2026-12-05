#!/bin/sh
# Smoke test for playwright-cli. CI runs it inside the freshly built image twice,
# before anything is published: once plainly, and once under the flags the host
# shim starts every container with (read-only root, tmpfs /tmp and home, no
# capabilities). Locally:
#
#   docker run --rm --entrypoint /bin/sh \
#     -v "$PWD/playwright-cli/smoke-test.sh:/smoke-test.sh:ro" <image> /smoke-test.sh
#
# It drives the CLI through pw-exec, the way the shim does, against a page
# served inside the container, so it needs no network.
set -eu

fail() { echo "FAIL: $*" >&2; exit 1; }

[ "$(id -u)" = 1000 ] || fail "running as UID $(id -u), expected 1000 (devuser)"
command -v playwright-cli >/dev/null 2>&1 || fail "playwright-cli is not on PATH"
[ "${NO_UPDATE_NOTIFIER:-}" = 1 ] || fail "NO_UPDATE_NOTIFIER is not 1, so the CLI would advise the agent to npm install -g"
[ "${PLAYWRIGHT_MCP_FILE_PATHS:-}" = absolute ] || fail "PLAYWRIGHT_MCP_FILE_PATHS is not 'absolute', so printed paths would not open on the host"
[ -f /opt/playwright-cli/skill/SKILL.md ] || fail "the CLI's skill is not at /opt/playwright-cli/skill, where the host sync script copies it from"

# Under the shim's flags, /tmp and the home directory are the only writable places.
out=$(mktemp -d /tmp/pw-smoke.XXXXXX)
export PLAYWRIGHT_MCP_OUTPUT_DIR="$out"
cd "$out"

port=8173
node -e '
  require("http").createServer((req, res) => {
    res.setHeader("content-type", "text/html");
    res.end("<title>pw smoke</title><h1>smoke page</h1>");
  }).listen(Number(process.argv[1]), "127.0.0.1");
' "$port" &
server=$!
trap 'kill "$server" 2>/dev/null; playwright-cli kill-all >/dev/null 2>&1 || true' EXIT

tries=0
until node -e 'fetch(process.argv[1]).then(() => process.exit(0), () => process.exit(1))' "http://127.0.0.1:$port/"; do
  tries=$((tries + 1))
  [ "$tries" -lt 50 ] || fail "the test page server did not start"
  sleep 0.1
done

rm -f /tmp/pw-heartbeat
pw-exec open "http://127.0.0.1:$port/" >open.log 2>&1 || { cat open.log >&2; fail "open failed"; }
grep -q 'Page Title: pw smoke' open.log || { cat open.log >&2; fail "open did not report the test page's title"; }
[ -f /tmp/pw-heartbeat ] || fail "pw-exec did not record the call in /tmp/pw-heartbeat for the idle watchdog"

# A second command reaches the same browser: the CLI's daemon outlives each
# command, which is what lets the shim run one docker exec per command.
pw-exec snapshot --filename=snap.yml >snap.log 2>&1 || { cat snap.log >&2; fail "snapshot failed"; }
grep -qF "[Snapshot]($out/snap.yml)" snap.log || { cat snap.log >&2; fail "snapshot did not print its absolute path under the output directory"; }
grep -q 'smoke page' snap.yml || fail "the snapshot file is missing the page's text"

pw-exec screenshot --filename=shot.png >shot.log 2>&1 || { cat shot.log >&2; fail "screenshot failed"; }
[ "$(head -c 4 shot.png | tail -c 3)" = PNG ] || fail "screenshot did not write a PNG"

# close-all and kill-all would close the browsers of other agents sharing the
# container, so pw-exec refuses them however the options before them are
# spelled. A boolean option takes a following true/false as its value, so
# "--json true close-all" runs close-all.
for args in "close-all" "kill-all" "-s other kill-all" "--session other close-all" "-s=other close-all" \
            "--raw false kill-all" "--json true close-all"; do
  # shellcheck disable=SC2086 # split on purpose: each entry is an argument list
  if pw-exec $args >/dev/null 2>&1; then rc=0; else rc=$?; fi
  [ "$rc" = 2 ] || fail "pw-exec $args exited $rc, expected the refusal's 2"
done
[ "$(pw-exec --raw eval 'document.title' 2>&1)" = '"pw smoke"' ] || fail "the browser did not survive the refused commands"
# The refusal keys on the command, not on any argument that happens to match.
pw-exec type close-all >/dev/null 2>&1 || fail "pw-exec refused 'type close-all', whose command is type"

pw-exec close >/dev/null 2>&1 || fail "close failed"

# The watchdog is the container's main process; with --rm, its exit removes the
# container. Run it with a short timeout and confirm it exits on its own.
if PW_IDLE_TIMEOUT=2 PW_IDLE_INTERVAL=1 timeout 30 pw-idle-watchdog 2>watchdog.log; then rc=0; else rc=$?; fi
[ "$rc" = 0 ] || fail "pw-idle-watchdog exited $rc instead of exiting on its own after 2 idle seconds"
grep -q 'exiting' watchdog.log || fail "pw-idle-watchdog exited without its idle message"

echo "ok: playwright-cli"
