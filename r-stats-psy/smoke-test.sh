#!/bin/sh
# Smoke test for r-stats-psy. CI runs it inside the freshly built image, before
# anything is published:
#
#   docker run --rm --entrypoint /bin/sh \
#     -v "$PWD/r-stats-psy/smoke-test.sh:/smoke-test.sh:ro" <image> /smoke-test.sh
#
# Checks this image's layer only; r-stats-base's test covers what it inherits.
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

tmp=$(mktemp -d)
cat > "$tmp/check.R" <<'R'
pkgs <- c("psych", "emmeans", "car", "effectsize", "heplots", "ppcor",
          "lm.beta", "agricolae", "mvoutlier", "interactions", "candisc",
          "corpcor", "Routliers", "Hmisc", "SHT", "factoextra", "lmerTest",
          "influence.ME", "HLMdiag", "multilevel", "effects", "rockchalk",
          "scatterplot3d", "glmnet", "VGAM", "pls", "mediation", "MBESS",
          "lavaan", "semPlot", "lavaanPlot", "glca", "DiscriMiner", "styler")
for (p in pkgs) suppressPackageStartupMessages(library(p, character.only = TRUE))

# The core workflow runs: a model, its marginal means, a type-II ANOVA, and a
# descriptive summary that agrees with base R.
fit <- lm(mpg ~ factor(cyl), data = mtcars)
stopifnot(nrow(as.data.frame(emmeans(fit, "cyl"))) == 3)
stopifnot("factor(cyl)" %in% rownames(car::Anova(fit)))
stopifnot(abs(psych::describe(mtcars$mpg)$mean - mean(mtcars$mpg)) < 1e-9)

# A canonical correlation runs on heplots' Rohwer data: 3 ability tests against
# 5 paired-associate tasks give 3 canonical variate pairs.
data(Rohwer, package = "heplots")
stopifnot(length(candisc::cancor(Rohwer[, 3:5], Rohwer[, 6:10])$cancor) == 3)

# Routliers' MCD screen (installed from the CRAN archive) returns one distance
# per case, and corpcor's shrinkage correlation matrix is positive definite.
mcd <- Routliers::outliers_mcd(mtcars[, c("mpg", "hp", "wt")], h = 0.75, alpha = 0.001)
stopifnot(length(mcd$dist_from_center) == nrow(mtcars))
stopifnot(corpcor::is.positive.definite(corpcor::cor.shrink(mtcars, verbose = FALSE)))
# The compiled model fitters run, not just load: lmerTest adds Satterthwaite
# p-values to an lme4 fit, and lavaan fits the three-factor CFA from its own
# documentation.
fit <- lmerTest::lmer(Reaction ~ Days + (Days | Subject), data = lme4::sleepstudy)
stopifnot("Pr(>|t|)" %in% colnames(coef(summary(fit))))
cfa <- lavaan::cfa("visual =~ x1 + x2 + x3; textual =~ x4 + x5 + x6; speed =~ x7 + x8 + x9",
                   data = lavaan::HolzingerSwineford1939)
stopifnot(lavaan::lavInspect(cfa, "converged"))
R
Rscript "$tmp/check.R" >"$tmp/check.log" 2>&1 || { tail -25 "$tmp/check.log" >&2; fail "the psychology stats stack does not work"; }

echo "ok: r-stats-psy"
