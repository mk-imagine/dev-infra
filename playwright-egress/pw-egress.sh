#!/bin/sh
# pw-egress: runs the playwright-egress proxy for one browser container.
#
#   PW_HOST_PORTS     optional space-separated ports on the host that the browser
#                     may reach through PW_HOST_NAME, e.g. a dev server: "5173 3000"
#   PW_HOST_NAME      the host's name for that opt-in (default host.docker.internal);
#                     only requests to this name are allowed, never its raw address
#   PW_BROWSER_HOST   the browser container's name; the proxy exits once it fails
#                     to resolve on their shared network twice in a row (removed
#                     browser), or if it never resolves within PW_BROWSER_GRACE
#                     seconds (default 120)
#   PW_EGRESS_INTERVAL seconds between those checks (default 15)
set -eu

ports=${PW_HOST_PORTS:-}
name=${PW_HOST_NAME:-host.docker.internal}
list=
for p in $ports; do
  case $p in ''|*[!0-9]*) echo "pw-egress: PW_HOST_PORTS must be port numbers separated by spaces: '$ports'" >&2; exit 2 ;; esac
  [ "$p" -ge 1 ] && [ "$p" -le 65535 ] || { echo "pw-egress: port out of range: $p" >&2; exit 2; }
  list="$list $p"
done
case $name in ''|*[!A-Za-z0-9.-]*) echo "pw-egress: bad PW_HOST_NAME: '$name'" >&2; exit 2 ;; esac

conf=/tmp/squid.conf
access=
if [ -n "$list" ]; then
  # -n: match only a request that names the host. Without it Squid looks up a
  # raw-IP URL's name in reverse DNS, and the host's address would match too.
  access="acl host_name dstdomain -n $name
acl host_ports port${list}
http_access allow host_name host_ports"
fi
awk -v access="$access" '{ if ($0 == "@HOST_ACCESS@") print access; else print }' /etc/pw-egress/squid.conf.in > "$conf"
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
