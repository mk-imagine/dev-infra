#!/bin/sh
# Smoke test for latex-sidecar. CI runs it inside the freshly built image,
# before anything is published, with the staging tree mounted read-only from
# the image, as repositories that pin the sidecar by digest mount it:
#
#   docker run --rm --entrypoint /bin/sh \
#     --mount type=image,source=<image>,target=/opt/TinyTeX,image-subpath=opt/staging/TinyTeX \
#     -v "$PWD/latex-sidecar/smoke-test.sh:/smoke-test.sh:ro" <image> /smoke-test.sh
#
# It compiles one document per way consumers use TeX.
set -eu

fail() { echo "FAIL: $*" >&2; exit 1; }

[ -x /opt/TinyTeX/bin/current/latexmk ] || fail "bin/current does not resolve to TinyTeX's binaries in the mounted tree"
if touch /opt/TinyTeX/.write-test 2>/dev/null; then
  fail "/opt/TinyTeX is writable; expected the read-only image mount"
fi

export PATH="/opt/TinyTeX/bin/current:$PATH"

# tlmgr ships in the tree; latex-cv installs its own list with it.
tlmgr --version >/dev/null 2>&1 || fail "tlmgr does not run"

tmp=$(mktemp -d)
cd "$tmp"

# build <latexmk engine flag> <file> <what failed>
build() {
  latexmk "$1" -interaction=nonstopmode -halt-on-error "$2" >"$2.log" 2>&1 \
    || { tail -25 "$2.log" >&2; fail "$3"; }
}

# pdfLaTeX beamer deck with moloch, which also needs pgfopts -- a dependency
# moloch's TeX Live metadata does not declare.
cat > beamer.tex <<'TEX'
\documentclass{beamer}
\usetheme{moloch}
\begin{document}
\begin{frame}{Smoke test}Beamer with the moloch theme.\end{frame}
\begin{frame}[standout]Done\end{frame}
\end{document}
TEX
build -pdf beamer.tex "pdfLaTeX could not build a moloch beamer deck"
[ -s beamer.pdf ] || fail "no PDF from the beamer deck"

# XeLaTeX with fontspec. XeTeX links against fontconfig; a missing library or
# an unbuilt xetex.fmt fails here, not at install time.
cat > xetex.tex <<'TEX'
\documentclass{article}
\usepackage{fontspec}
\begin{document}
fontspec under XeLaTeX.
\end{document}
TEX
build -xelatex xetex.tex "XeLaTeX could not build a fontspec document"
[ -s xetex.pdf ] || fail "no PDF from XeLaTeX"

# Outline fonts for T1 text and TS1 symbols (cm-super). A bitmap fallback
# still builds, so the check reads the font list pdfTeX writes at the end of
# its log: a bitmap font appears there as <name>.<dpi>pk.
cat > fonts.tex <<'TEX'
\documentclass{article}
\usepackage[T1]{fontenc}
\begin{document}
Caf\'e at 25\textdegree{}, $3$\texttimes{}$4$.
\end{document}
TEX
build -pdf fonts.tex "pdfLaTeX could not build a T1 and TS1 document"
if grep -q -E '[0-9]+pk>' fonts.log; then
  fail "pdfLaTeX embedded bitmap fonts for T1/TS1 text: $(grep -o -E '[a-z0-9]+\.[0-9]+pk' fonts.log | sort -u | tr '\n' ' ')"
fi

# biblatex with biber, its default backend; latexmk runs biber by itself.
cat > refs.bib <<'BIB'
@article{knuth1984,
  author  = {Knuth, Donald E.},
  title   = {Literate Programming},
  journal = {The Computer Journal},
  year    = {1984},
  volume  = {27},
  number  = {2},
  pages   = {97--111}
}
BIB
cat > biblatex.tex <<'TEX'
\documentclass{article}
\usepackage{biblatex}
\addbibresource{refs.bib}
\begin{document}
A citation \cite{knuth1984}.
\printbibliography
\end{document}
TEX
build -pdf biblatex.tex "pdfLaTeX could not build a biblatex document with biber"
grep -q 'Literate Programming' biblatex.bbl || fail "biber did not write the bibliography"

# LuaLaTeX with fontspec. luaotfload writes its font database to the first
# writable directory in TEXMFCACHE, so on the read-only mount this fails unless
# TEXMFVAR is outside the tree (see the Dockerfile).
cat > luatex.tex <<'TEX'
\documentclass{article}
\usepackage{fontspec}
\begin{document}
fontspec under LuaLaTeX.
\end{document}
TEX
build -lualatex luatex.tex "LuaLaTeX could not build a fontspec document"
[ -s luatex.pdf ] || fail "no PDF from LuaLaTeX"

# py-manim's path: its default template, compiled to DVI and converted with
# dvisvgm --no-fonts, which is exactly what manim's Tex/MathTex runs.
cat > manim.tex <<'TEX'
\documentclass[preview]{standalone}
\usepackage[english]{babel}
\usepackage{amsmath}
\usepackage{amssymb}
\begin{document}
$\displaystyle \int_0^1 x^2\,dx = \frac{1}{3}$
\end{document}
TEX
latex -interaction=nonstopmode -halt-on-error manim.tex >manim.log 2>&1 \
  || { tail -25 manim.log >&2; fail "latex (DVI mode) failed on manim's template"; }
dvisvgm --no-fonts manim.dvi -o manim.svg >/dev/null 2>&1 || fail "dvisvgm could not convert the DVI"
grep -q '<svg' manim.svg || fail "dvisvgm did not produce an SVG"

echo "ok: latex-sidecar"
