#!/bin/sh
# pw-egress: the playwright-egress proxy for one browser container.
#
#   pw-egress                  run Squid; the container's main process
#   pw-egress set-ports PORTS  replace the host ports the browser may reach;
#                              applies to the next request, no reload ("" = none)
#   pw-egress ports            print the ports in effect
#   pw-egress optin-helper     Squid's external ACL helper (not for direct use)
#
# Environment of the main process (docker exec inherits it):
#   PW_HOST_PORTS      initial host ports, space-separated, e.g. "5173 3000";
#                      only read when set, so a set-ports that runs while the
#                      proxy starts is never overwritten (no file = no ports)
#   PW_HOST_NAME       the host's name (default host.docker.internal); the ports
#                      are open only to requests naming it, never its raw address
#   PW_BROWSER_HOST    the browser container's name; the proxy exits once it fails
#                      to resolve twice in a row (browser removed), or if it never
#                      resolves within PW_BROWSER_GRACE seconds (default 120)
#   PW_EGRESS_INTERVAL seconds between those checks (default 15)
set -eu
set -f   # no globbing: port lists are split on spaces, never expanded

template=/etc/pw-egress/squid.conf.in
conf=/tmp/squid.conf
state=/tmp/pw-host-ports

die() { echo "pw-egress: $*" >&2; exit 2; }

# Validated ports, sorted and deduplicated, on one line. Validate before the
# pipeline: a die inside it would only end the pipeline's subshell.
normalize() {
  for p in $1; do
    case $p in ''|0*|*[!0-9]*) die "ports must be numbers from 1 to 65535 separated by spaces: '$1'" ;; esac
    { [ "${#p}" -le 5 ] && [ "$p" -le 65535 ]; } || die "port out of range: $p"
  done
  for p in $1; do echo "$p"; done | sort -n -u | tr '\n' ' ' | sed 's/ $//'
}

set_ports() {
  ports=$(normalize "$1")
  printf '%s\n' "$ports" > "$state.new"
  mv -f "$state.new" "$state"
}

case ${1:-run} in
  set-ports) [ $# = 2 ] || die "usage: pw-egress set-ports 'PORT ...'"; set_ports "$2"; exit 0 ;;
  ports) [ ! -e "$state" ] || cat "$state"; exit 0 ;;
  optin-helper)
    # One request per line from Squid: the port. Answer OK if it is listed.
    while read -r port _; do
      allowed=
      [ ! -r "$state" ] || read -r allowed < "$state" || true
      case $port in ''|*[!0-9]*) echo ERR; continue ;; esac
      case " $allowed " in *" $port "*) echo OK ;; *) echo ERR ;; esac
    done
    exit 0 ;;
  run) ;;
  *) die "unknown command: $1" ;;
esac

name=${PW_HOST_NAME:-host.docker.internal}
case $name in ''|*[!A-Za-z0-9.-]*) die "bad PW_HOST_NAME: '$name'" ;; esac
[ -z "${PW_HOST_PORTS+set}" ] || set_ports "$PW_HOST_PORTS"
sed "s/@HOST_NAME@/$name/" "$template" > "$conf"
squid -k parse -f "$conf" >/dev/null 2>&1 || { squid -k parse -f "$conf"; exit 2; }

squid -N -f "$conf" &
pid=$!
trap 'kill "$pid" 2>/dev/null' TERM INT

browser=${PW_BROWSER_HOST:-}
grace=${PW_BROWSER_GRACE:-120}
interval=${PW_EGRESS_INTERVAL:-15}
start=$(date +%s)
seen=0 misses=0
while kill -0 "$pid" 2>/dev/null; do
  if [ -n "$browser" ]; then
    if getent hosts "$browser" >/dev/null 2>&1; then
      seen=1 misses=0
    else
      misses=$((misses + 1))
      if [ "$seen" = 1 ]; then gone=$(( misses >= 2 )); else gone=$(( $(date +%s) - start >= grace )); fi
      if [ "$gone" = 1 ]; then
        echo "pw-egress: browser $browser is gone, exiting" >&2
        kill "$pid" 2>/dev/null || true
        wait "$pid" || true
        exit 0
      fi
    fi
  fi
  sleep "$interval" &
  wait $! || true
done
wait "$pid"
