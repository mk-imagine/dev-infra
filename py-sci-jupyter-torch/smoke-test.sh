#!/bin/sh
# Smoke test for py-sci-jupyter-torch. CI runs it inside the freshly built image,
# before anything is published:
#
#   docker run --rm --entrypoint /bin/sh \
#     -v "$PWD/py-sci-jupyter-torch/smoke-test.sh:/smoke-test.sh:ro" <image> /smoke-test.sh
#
# Checks this image's layer only; its ancestors' tests cover what it inherits.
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

python3 - <<'PY' || fail "the torch stack does not run"
import torch
import torchaudio
import torchvision
from torchvision.ops import nms

# CPU wheels by design (requirements.txt uses the /whl/cpu index).
assert torch.version.cuda is None, f"expected CPU wheels, got a CUDA {torch.version.cuda} build"

x = torch.arange(6, dtype=torch.float32).reshape(2, 3)
assert x.sum().item() == 15.0

# torchvision's compiled ops load against this torch. A version mismatch
# between the two wheels imports fine and fails here.
boxes = torch.tensor([[0.0, 0.0, 1.0, 1.0], [0.0, 0.0, 1.0, 1.0]])
assert nms(boxes, torch.tensor([0.9, 0.8]), 0.5).tolist() == [0]
PY

echo "ok: py-sci-jupyter-torch"
