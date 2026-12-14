#!/bin/sh
# Smoke test for r-stats-base. CI runs it inside the freshly built image, before
# anything is published:
#
#   docker run --rm --entrypoint /bin/sh \
#     -v "$PWD/r-stats-base/smoke-test.sh:/smoke-test.sh:ro" <image> /smoke-test.sh
#
# install.R already fails the build when a package does not install. This checks
# that packages load -- a missing shared library installs fine and fails here --
# and that the pieces work together.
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

for tool in R Rscript pandoc radian git jq tmux curl wget; do
  command -v "$tool" >/dev/null 2>&1 || fail "$tool is not on PATH"
done
radian --version >/dev/null 2>&1 || fail "radian does not run"

tmp=$(mktemp -d)
cat > "$tmp/check.R" <<'R'
pkgs <- c("dplyr", "tidyverse", "readxl", "reshape2", "ggplot2", "latex2exp",
          "rmarkdown", "knitr", "formatR", "caret", "languageserver", "httpgd",
          "lintr", "styler", "processx", "later", "jsonlite", "rcompanion",
          "languageR")
for (p in pkgs) suppressPackageStartupMessages(library(p, character.only = TRUE))

# languageserver's default backends work: lintr finds a lint, styler formats.
lints <- lintr::lint(text = "x = 1\n", linters = lintr::assignment_linter())
stopifnot(length(lints) == 1L)
stopifnot(identical(as.character(styler::style_text("x<-1")), "x <- 1"))

# A graphics device works, not just ggplot2's code.
plot <- ggplot(mtcars, aes(wt, mpg)) + geom_point()
ggsave(file.path(tempdir(), "plot.pdf"), plot, width = 3, height = 2)
stopifnot(file.size(file.path(tempdir(), "plot.pdf")) > 0)

# rmarkdown -> knitr -> pandoc, end to end.
rmd <- file.path(tempdir(), "report.Rmd")
writeLines(c("---", "title: smoke-test", "output: html_document", "---", "", "Answer: `r 6 * 7`"), rmd)
html <- rmarkdown::render(rmd, quiet = TRUE)
stopifnot(any(grepl("Answer: 42", readLines(html, warn = FALSE))))
R
Rscript "$tmp/check.R" >"$tmp/check.log" 2>&1 || { tail -25 "$tmp/check.log" >&2; fail "the R stack does not work"; }

echo "ok: r-stats-base"
