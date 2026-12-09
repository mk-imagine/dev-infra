#!/bin/sh
# Smoke test for latex-cv. CI runs it inside the freshly built image, before
# anything is published:
#
#   docker run --rm --entrypoint /bin/sh \
#     -v "$PWD/latex-cv/smoke-test.sh:/smoke-test.sh:ro" <image> /smoke-test.sh
#
# The image's contract is TeX without the latex-shared volume: nothing is
# mounted at /opt/TinyTeX here, so everything below runs on the baked TinyTeX.
# It typesets with what the CV style loads (fontspec, ebgaramond, microtype
# under XeLaTeX) and reads the PDF back with latex-base's poppler tools.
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

# The TeX is in the image, reached through the bin/current symlink the
# Dockerfile makes (the sidecar's entrypoint makes it only in a volume).
xelatex=$(command -v xelatex) || fail "xelatex is not on PATH without the latex-shared volume"
case "$xelatex" in
  /opt/TinyTeX/bin/current/xelatex) ;;
  *) fail "xelatex resolves to $xelatex, not the baked /opt/TinyTeX/bin/current" ;;
esac
tlmgr --version >/dev/null 2>&1 || fail "tlmgr does not run"

tmp=$(mktemp -d)
cd "$tmp"

# Every package the CV repository's shared style loads, so an upstream change that
# breaks one (hyperref's nameref was split out, for one) fails here.
cat > cv.tex <<'TEX'
\documentclass{article}
\usepackage{fontspec}
\usepackage{ebgaramond}
\usepackage[protrusion=true]{microtype}
\usepackage{amssymb, array, enumitem, etoolbox, graphicx, multicol, tikz, xcolor}
\usepackage[colorlinks]{hyperref}
\begin{document}
\section{Smoke test}\label{s}
EB Garamond under XeLaTeX with microtype protrusion, 2026--2027.
\begin{itemize}[nosep]\item See \nameref{s}.\end{itemize}
\end{document}
TEX
latexmk -xelatex -interaction=nonstopmode -halt-on-error cv.tex >build.log 2>&1 \
  || { tail -25 build.log >&2; fail "XeLaTeX could not build a document with the CV style's packages"; }

# XeLaTeX exits 0 when a font lacks a glyph; it only logs it and leaves a blank.
# One entry is expected and harmless: under fontspec, ebgaramond.sty loads its
# capitals-only Initials font with \newfontface at \usepackage time, and fontspec
# asks every font it loads for a space, which that font does not have. Every
# document that loads ebgaramond logs it, and no text is set in that font.
missing=$(grep 'Missing character' cv.log \
  | grep -v -E 'There is no .* \(U\+0020\) in font \[EBGaramond-Initials\.otf\]' || true)
if [ -n "$missing" ]; then
  echo "$missing" >&2
  fail "the document typeset with missing glyphs"
fi
pdffonts cv.pdf | grep -q EBGaramond || { pdffonts cv.pdf >&2; fail "EB Garamond is not embedded in the PDF"; }
pdftotext cv.pdf - | grep -q 'EB Garamond under XeLaTeX' || fail "pdftotext did not find the document's text"

echo "ok: latex-cv"
