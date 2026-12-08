#!/bin/sh
# Smoke test for py-sci-jupyter-ml. CI runs it inside the freshly built image,
# before anything is published:
#
#   docker run --rm --entrypoint /bin/sh \
#     -v "$PWD/py-sci-jupyter-ml/smoke-test.sh:/smoke-test.sh:ro" <image> /smoke-test.sh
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

# Each library runs, not just imports. scikit-optimize in particular has broken
# before against newer numpy and scikit-learn releases while still importing.
python3 - <<'PY' || fail "the ML stack does not run"
import numpy as np
import optuna
from sklearn.linear_model import LinearRegression
from skopt import gp_minimize

model = LinearRegression().fit(np.array([[0.0], [1.0], [2.0]]), np.array([1.0, 3.0, 5.0]))
assert abs(model.coef_[0] - 2.0) < 1e-9, model.coef_

optuna.logging.set_verbosity(optuna.logging.WARNING)
study = optuna.create_study()
study.optimize(lambda trial: trial.suggest_float("x", -1.0, 1.0) ** 2, n_trials=3)
assert len(study.trials) == 3

result = gp_minimize(lambda v: (v[0] - 0.5) ** 2, [(-1.0, 1.0)],
                     n_calls=4, n_initial_points=2, random_state=0)
assert len(result.func_vals) == 4
PY

echo "ok: py-sci-jupyter-ml"
