#!/bin/sh
# Smoke test for py-manim. CI runs it inside the freshly built image, before
# anything is published, with the image's devcontainer.metadata label passed in:
#
#   docker run --rm --entrypoint /bin/sh -e DEVCONTAINER_METADATA="<label>" \
#     -v "$PWD/py-manim/smoke-test.sh:/smoke-test.sh:ro" <image> /smoke-test.sh
#
# Checks this image's layer only; its ancestors' tests cover what it inherits.
# MathTex needs TeX mounted at /opt/TinyTeX, which CI does not mount, so this
# renders a Text scene: that exercises Pango, Cairo and ffmpeg without TeX.
# latex-distro's test covers manim's TeX path (latex -> DVI -> dvisvgm).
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

for tool in manim ffmpeg; do
  command -v "$tool" >/dev/null 2>&1 || fail "$tool is not on PATH"
done

# Set in the image itself so a plain `docker run` finds TinyTeX once mounted.
case ":$PATH:" in
  *:/opt/TinyTeX/bin/current:*) ;;
  *) fail "/opt/TinyTeX/bin/current is not on PATH ($PATH)" ;;
esac

python3 -c 'import yaml; yaml.safe_load("a: 1")' || fail "PyYAML is not importable"

python3 - <<'PY' || fail "devcontainer.metadata label is missing, or mounts something"
import json, os
entry = json.loads(os.environ.get("DEVCONTAINER_METADATA") or "null")[0]
assert not entry.get("mounts"), entry.get("mounts")
assert entry["remoteEnv"]["PATH"].startswith("/opt/TinyTeX/bin/current:"), entry["remoteEnv"]
PY

tmp=$(mktemp -d)
cat > "$tmp/scene.py" <<'PY'
from manim import Scene, Text

class Smoke(Scene):
    def construct(self):
        self.add(Text("smoke-test"))
        self.wait(0.2)
PY
cd "$tmp"
manim -ql --disable_caching --media_dir "$tmp/media" -o smoke scene.py Smoke >render.log 2>&1 \
  || { tail -25 render.log >&2; fail "manim could not render a Text scene"; }
find "$tmp/media" -name 'smoke.mp4' -size +0 | grep -q . || fail "manim rendered no video"

echo "ok: py-manim"
