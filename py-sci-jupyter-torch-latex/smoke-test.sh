#!/bin/sh
# Smoke test for py-sci-jupyter-torch-latex. CI runs it inside the freshly built
# image, before anything is published, with the image's devcontainer.metadata
# label passed in:
#
#   docker run --rm --entrypoint /bin/sh -e DEVCONTAINER_METADATA="<label>" \
#     -v "$PWD/py-sci-jupyter-torch-latex/smoke-test.sh:/smoke-test.sh:ro" <image> /smoke-test.sh
#
# This image adds no packages -- only the devcontainer.metadata label -- so the
# label is its whole contract.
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

python3 - <<'PY' || fail "devcontainer.metadata label is missing or wrong"
import json, os
entry = json.loads(os.environ.get("DEVCONTAINER_METADATA") or "null")[0]
assert any("source=latex-shared" in m and "target=/opt/TinyTeX" in m for m in entry["mounts"]), entry.get("mounts")
assert entry["remoteEnv"]["PATH"].startswith("/opt/TinyTeX/bin/current:"), entry["remoteEnv"]
assert "James-Yu.latex-workshop" in entry["customizations"]["vscode"]["extensions"], entry["customizations"]
PY

# The torch stack underneath still loads through the label layer.
python3 -c "import torch, torchvision" || fail "torch no longer imports"

echo "ok: py-sci-jupyter-torch-latex"
