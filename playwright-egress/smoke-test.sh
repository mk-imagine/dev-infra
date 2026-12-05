#!/bin/bash
# Smoke test for playwright-egress. CI runs it inside the freshly built image
# twice, before anything is published: once plainly, and once under the flags
# the host shim starts every proxy with (read-only root, tmpfs /tmp, no
# capabilities). Locally:
#
#   docker run --rm --entrypoint /bin/sh \
#     -v "$PWD/playwright-egress/smoke-test.sh:/smoke-test.sh:ro" <image> /smoke-test.sh
#
# It needs no network. Each request goes to the proxy over bash's /dev/tcp, and
# Squid's X-Squid-Error header tells a refusal (ERR_ACCESS_DENIED) from an
# allowed request that found nothing listening (ERR_CONNECT_FAIL).
# CI starts every smoke test with /bin/sh; this one needs bash for /dev/tcp.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"
set -euo pipefail

fail() { echo "FAIL: $*" >&2; exit 1; }

[ "$(id -u)" = 1000 ] || fail "running as UID $(id -u), expected 1000 (devuser)"
command -v pw-egress >/dev/null || fail "pw-egress is not on PATH"
command -v squid >/dev/null || fail "squid is not on PATH"

# ask METHOD TARGET -> "<status> <X-Squid-Error code>"
ask() {
  local resp
  exec 3<>/dev/tcp/127.0.0.1/3128
  printf '%s %s HTTP/1.1\r\nHost: %s\r\nConnection: close\r\n\r\n' "$1" "$2" "${2#*://}" >&3
  resp=$(timeout 15 cat <&3 | tr -d '\r' | head -c 8192 || true)
  exec 3<&- 3>&-
  printf '%s %s\n' "$(printf '%s\n' "$resp" | head -1 | cut -d' ' -f2)" \
    "$(printf '%s\n' "$resp" | sed -n 's/^X-Squid-Error: \([A-Z_]*\).*/\1/p' | head -1)"
}
expect() { # expect "<status> <code>" METHOD TARGET
  local got; got=$(ask "$2" "$3")
  [ "$got" = "$1" ] || fail "$2 $3 through the proxy gave '$got', expected '$1' (case: $case)"
}

pid=
proxy() { # proxy LABEL [VAR=value ...]: start pw-egress with the given environment
  case=$1; shift
  [ -n "$pid" ] && { kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null || true; }
  # Append: Squid reopens /dev/stdout for the access log, and a plain redirect
  # would let that second handle overwrite the file from its start.
  env "$@" pw-egress >>"/tmp/pw-egress-$case.log" 2>&1 &
  pid=$!
  for _ in $(seq 50); do (exec 3<>/dev/tcp/127.0.0.1/3128) 2>/dev/null && return 0; sleep 0.2; done
  cat "/tmp/pw-egress-$case.log" >&2; fail "the proxy did not start ($case)"
}
trap '[ -n "$pid" ] && kill "$pid" 2>/dev/null; true' EXIT

denied="403 ERR_ACCESS_DENIED"
allowed="503 ERR_CONNECT_FAIL"   # allowed through, but nothing listens there

# Default: every local destination is refused, by address or by a name that resolves to one.
proxy default
[ -z "$(pw-egress ports)" ] || fail "with no PW_HOST_PORTS, pw-egress ports printed '$(pw-egress ports)'"
[ ! -e /tmp/pw-host-ports ] || fail "with no PW_HOST_PORTS, pw-egress wrote /tmp/pw-host-ports at start"
expect "$denied" GET http://127.0.0.1:9/
expect "$denied" GET http://localhost:9/
expect "$denied" GET http://0.250.250.254:9/       # OrbStack's host.docker.internal
expect "$denied" GET http://192.168.65.254:9/      # Docker Desktop's
expect "$denied" GET http://10.1.2.3:9/
expect "$denied" GET http://169.254.169.254/       # cloud metadata
expect "$denied" GET 'http://[::1]:9/'
expect "$denied" GET 'http://[::ffff:127.0.0.1]:9/'
expect "$denied" CONNECT 127.0.0.1:443
expect "$denied" CONNECT localhost:9

# The shim's way: start with no ports, then set-ports while the proxy runs.
proxy late PW_HOST_NAME=localhost
[ ! -e /tmp/pw-host-ports ] || fail "with no PW_HOST_PORTS, pw-egress wrote /tmp/pw-host-ports at start"
expect "$denied" GET http://localhost:9/
pw-egress set-ports 9
expect "$allowed" GET http://localhost:9/
pw-egress set-ports ""
expect "$denied" GET http://localhost:9/
rm -f /tmp/pw-host-ports

# Opt-in: only the named host and the listed ports, never the raw address.
proxy optin PW_HOST_NAME=localhost "PW_HOST_PORTS=9 5173"
[ "$(pw-egress ports)" = "9 5173" ] || fail "pw-egress ports printed '$(pw-egress ports)', expected '9 5173'"
expect "$allowed" GET http://localhost:9/
expect "$allowed" CONNECT localhost:9
expect "$denied" GET http://localhost:10/
expect "$denied" GET http://127.0.0.1:9/
expect "$denied" GET http://10.1.2.3:9/
# Squid writes the access log a moment after answering.
for _ in $(seq 25); do grep -Eq 'TCP_DENIED/403 [0-9]+ GET http://localhost:10/' /tmp/pw-egress-optin.log && break; sleep 0.2; done
grep -Eq 'TCP_DENIED/403 [0-9]+ GET http://localhost:10/' /tmp/pw-egress-optin.log || fail "the access log did not reach the container's output"

# set-ports changes the running proxy's opt-in for the very next request.
pw-egress set-ports "10 10"
[ "$(pw-egress ports)" = 10 ] || fail "after set-ports '10 10', pw-egress ports printed '$(pw-egress ports)'"
expect "$allowed" GET http://localhost:10/
expect "$denied" GET http://localhost:9/
pw-egress set-ports ""
expect "$denied" GET http://localhost:10/

# Bad ports are refused, and leave the opt-in as it was.
for bad in "80;rm" "0" "080" "70000" "99999999999999999999" "-1" "80 x" "*"; do
  if pw-egress set-ports "$bad" >/dev/null 2>&1; then rc=0; else rc=$?; fi
  [ "$rc" = 2 ] || fail "pw-egress set-ports '$bad' exited $rc, expected 2"
  if env PW_HOST_PORTS="$bad" pw-egress >/dev/null 2>&1; then rc=0; else rc=$?; fi
  [ "$rc" = 2 ] || fail "pw-egress with PW_HOST_PORTS='$bad' exited $rc, expected 2"
done
[ -z "$(pw-egress ports)" ] || fail "a refused set-ports changed the opt-in to '$(pw-egress ports)'"
if env PW_HOST_NAME="a b" pw-egress >/dev/null 2>&1; then rc=0; else rc=$?; fi
[ "$rc" = 2 ] || fail "pw-egress with PW_HOST_NAME='a b' exited $rc, expected 2"

# The proxy exits on its own once its browser is gone (here: never resolves).
kill "$pid"; wait "$pid" 2>/dev/null || true; pid=
if PW_BROWSER_HOST=no-such-browser.invalid PW_BROWSER_GRACE=2 PW_EGRESS_INTERVAL=1 timeout 30 pw-egress >/tmp/pw-egress-gone.log 2>&1; then rc=0; else rc=$?; fi
[ "$rc" = 0 ] || fail "pw-egress exited $rc instead of exiting on its own when its browser was gone"
grep -q 'is gone, exiting' /tmp/pw-egress-gone.log || fail "pw-egress exited without its browser-gone message"

echo "ok: playwright-egress"
