#!/bin/sh
# Smoke test for plantuml. CI runs it inside the freshly built image, before
# anything is published:
#
#   docker run --rm --entrypoint /bin/sh \
#     -v "$PWD/plantuml/smoke-test.sh:/smoke-test.sh:ro" <image> /smoke-test.sh
set -eu

# CI starts this script as root (--entrypoint /bin/sh). Re-run it through the
# image's dev-entrypoint, as a real run starts, so the checks below run as the
# user the image steps down to: devuser on a normal Docker host.
if [ "$(id -u)" = 0 ] && [ -z "${SMOKE_VIA_ENTRYPOINT:-}" ]; then
  SMOKE_VIA_ENTRYPOINT=1 exec /usr/local/bin/dev-entrypoint /bin/sh "$0" "$@"
fi

fail() { echo "FAIL: $*" >&2; exit 1; }

# dev-entrypoint runs the command as devuser on a normal Docker host, and as root
# under rootless Docker, where root is the host user who owns the mounted files
# ("User inside containers" in CLAUDE.md).
read -r inside outside count </proc/self/uid_map
if [ "$inside $outside $count" = "0 0 4294967295" ]; then expect=1000; else expect=0; fi
[ "$(id -u)" = "$expect" ] || fail "running as UID $(id -u), expected $expect"
[ "$HOME" = /home/devuser ] || fail "HOME is $HOME, expected /home/devuser"
command -v plantuml >/dev/null 2>&1 || fail "plantuml is not on PATH"
plantuml -version 2>&1 | grep -q 'PlantUML version' || fail "plantuml -version reported no version"

# Class and component diagrams are laid out by Graphviz; plantuml's own check
# confirms it can find and run dot.
plantuml -testdot 2>&1 | grep -q 'Installation seems OK' || fail "plantuml cannot run Graphviz dot"

tmp=$(mktemp -d)
cat > "$tmp/sequence.puml" <<'UML'
@startuml
Alice -> Bob: smoke test
@enduml
UML
cat > "$tmp/class.puml" <<'UML'
@startuml
class Workflow
class Image
Workflow --> Image : builds
@enduml
UML
plantuml -tsvg "$tmp/sequence.puml" "$tmp/class.puml" >/dev/null 2>&1 || fail "plantuml failed to render"
grep -q 'smoke test' "$tmp/sequence.svg" || fail "sequence diagram SVG is missing its text"
grep -q 'Workflow' "$tmp/class.svg" || fail "class diagram SVG (laid out by Graphviz) is missing its text"

echo "ok: plantuml"
