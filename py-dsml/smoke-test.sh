#!/bin/sh
# Smoke test for py-dsml. CI runs it inside the freshly built image, before
# anything is published:
#
#   docker run --rm --entrypoint /bin/sh \
#     -v "$PWD/py-dsml/smoke-test.sh:/smoke-test.sh:ro" <image> /smoke-test.sh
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

case ":$PATH:" in
  *:/home/devuser/.local/bin:*) ;;
  *) fail "/home/devuser/.local/bin is not on PATH ($PATH)" ;;
esac

command -v rsvg-convert >/dev/null 2>&1 || fail "rsvg-convert is not on PATH"

# fontconfig substitutes silently: a missing family shows up as wrong glyph
# metrics in a figure, never as an error.
family=$(fc-match -f '%{family}' DejaVuSans)
case "$family" in
  *"DejaVu Sans"*) ;;
  *) fail "DejaVu Sans is not installed; fontconfig substituted '$family'" ;;
esac

python3 -m pytest --version >/dev/null 2>&1 || fail "pytest does not run"

# COLAB PARITY. This image is the CSC 408 / CSC 509 execution gate and those
# notebooks run for students only in Google Colab, so every installed package
# that Colab also has must carry Colab's exact version (see requirements.txt for
# the reasoning and the measured consequences of drift). The image keeps the
# constraints it was built from; this fails on any package that differs, which
# is how an ancestor, a transitive dependency or a resolver change quietly
# winning over a pin shows up. A publish that does not match Colab is worse
# than no publish. A different Python patch release is only reported: the
# interpreter comes from py-sci-base.
python3 /usr/local/share/py-dsml/colab-pins.py verify \
  /usr/local/share/py-dsml/colab-constraints.txt /usr/local/share/py-dsml/requirements.txt \
  || fail "the installed packages do not match Colab"

out=$(python3 - <<'PY'
import os, tempfile
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import dill, gdown, imagehash, nbclient, nbformat, seaborn, torch
from PIL import Image

d = tempfile.mkdtemp()

# Executing a notebook is what this image is for.
nb = nbformat.v4.new_notebook()
nb.cells = [nbformat.v4.new_code_cell("print(6 * 7)")]
nbclient.NotebookClient(nb, kernel_name="python3", timeout=120).execute()
assert nb.cells[0].outputs[0]["text"].strip() == "42", nb.cells[0].outputs

# A seaborn figure to both raster and vector.
fig, ax = plt.subplots()
seaborn.lineplot(x=[0, 1, 2], y=[0, 1, 4], ax=ax)
fig.savefig(os.path.join(d, "figure.png"))
fig.savefig(os.path.join(d, "figure.svg"))

# dill round-trips what pickle cannot.
assert dill.loads(dill.dumps(lambda v: v + 1))(1) == 2

# imagehash on the rendered figure.
assert len(str(imagehash.phash(Image.open(os.path.join(d, "figure.png"))))) == 16

# TensorBoard: a training loop's SummaryWriter output must be readable back,
# because a stored notebook output cannot hold the live %tensorboard view and
# gate captures re-plot the logged curves from the event files instead.
from torch.utils.tensorboard import SummaryWriter
from tensorboard.backend.event_processing.event_accumulator import EventAccumulator
logdir = os.path.join(d, "runs")
w = SummaryWriter(logdir)
for step in range(3):
    w.add_scalar("loss", 1.0 / (step + 1), step)
w.close()
ea = EventAccumulator(logdir)
ea.Reload()
assert [round(e.value, 3) for e in ea.Scalars("loss")] == [1.0, 0.5, 0.333]

# torchvision decodes through PIL into a tensor.
from torchvision.transforms.functional import pil_to_tensor
assert pil_to_tensor(Image.open(os.path.join(d, "figure.png"))).dim() == 3
print(d)
PY
) || fail "notebook execution, plotting, dill, gdown, imagehash, tensorboard or torchvision does not work"

rsvg-convert "$out/figure.svg" -o "$out/from-svg.png" || fail "rsvg-convert could not render the SVG"
[ -s "$out/from-svg.png" ] || fail "rsvg-convert produced an empty PNG"

echo "ok: py-dsml"
