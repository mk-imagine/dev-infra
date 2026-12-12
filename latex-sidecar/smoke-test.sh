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

# APA papers, first route: the apa7 class with biblatex-apa and biber. Journal
# mode loads txfonts and flushend.sty only if they are installed and quietly
# does without them, so the log is checked for both; the mask option loads
# substr.
cat > apa7-biblatex.tex <<'TEX'
\documentclass[jou,mask]{apa7}
\usepackage[american]{babel}
\usepackage{csquotes}
\usepackage[style=apa,backend=biber]{biblatex}
\addbibresource{refs.bib}
\title{Smoke Test}
\authorsnames{A. Author}
\authorsaffiliations{An Affiliation}
\leftheader{Author}
\abstract{An abstract.}
\begin{document}
\maketitle
A citation \parencite{knuth1984}.
\begin{table}[h]
\caption{A Table}
\begin{threeparttable}
\begin{tabular}{ll}a & b\end{tabular}
\begin{tablenotes}\item \textit{Note.} A note.\end{tablenotes}
\end{threeparttable}
\end{table}
\printbibliography
\end{document}
TEX
build -pdf apa7-biblatex.tex "pdfLaTeX could not build an apa7 document with biblatex-apa"
grep -q 'Literate Programming' apa7-biblatex.bbl || fail "biber did not write the APA bibliography"
grep -q 'apa7.cls: Using txfonts' apa7-biblatex.log || fail "apa7 journal mode fell back from txfonts"
for sty in flushend substr; do
  grep -q "/$sty.sty" apa7-biblatex.log || fail "apa7 did not load $sty.sty"
done

# APA papers, second route: BibTeX with apacite, which apa7's natbib option
# loads. Manuscript mode loads endfloat; draftfirst loads draftwatermark.
cat > apa7-apacite.tex <<'TEX'
\documentclass[man,natbib,draftfirst]{apa7}
\usepackage[american]{babel}
\title{Smoke Test}
\authorsnames{A. Author}
\authorsaffiliations{An Affiliation}
\leftheader{Author}
\abstract{An abstract.}
\begin{document}
\maketitle
A citation \citep{knuth1984}.
\bibliography{refs}
\end{document}
TEX
build -pdf apa7-apacite.tex "pdfLaTeX could not build an apa7 document with apacite"
grep -q 'Literate Programming' apa7-apacite.bbl || fail "BibTeX did not write the apacite bibliography"
for sty in endfloat draftwatermark; do
  grep -q "/$sty.sty" apa7-apacite.log || fail "apa7 did not load $sty.sty"
done

# The CTAN packages MDPI's journal class loads, in its order and with its
# options. The class itself ships with MDPI's template, whose files may not be
# posted publicly, so it is not compiled here. epstopdf stands in for the EPS
# logo on the class's title page: loading it needs grfext, and converting an
# EPS file needs Ghostscript from latex-base, which this image lacks. The text
# uses each font the class needs, so a missing one fails the build or shows up
# as a bitmap font.
cat > mdpi-packages.tex <<'TEX'
\documentclass{article}
\usepackage[T1]{fontenc}
\usepackage{lastpage,graphicx,epstopdf,amsmath,amssymb}
\usepackage[right,mathlines]{lineno}
\usepackage{mathpazo,booktabs,tabto,xcolor,colortbl,soul,multirow,microtype}
\usepackage{changepage,attrib,upgreek,array,tabularx,pbox}
\usepackage[subfigure,titles]{tocloft}
\usepackage{marginnote,marginfix,enotez,xstring}
\usepackage[labelformat=simple]{subfig}
\usepackage{alphalph}
\usepackage[normalem]{ulem}
\usepackage{wasysym,mathcomp,bm,bbm,verse,hyperref}
\usepackage[capitalise,noabbrev]{cleveref}
\usepackage{scrextend,newfloat,caption,draftwatermark,seqsplit}
\begin{document}
\linenumbers
Palatino text in \textsc{small caps}, $\upalpha + x^{2}$, $\tcperthousand$,
\smiley, \hl{highlighted} and \uuline{underlined}, page 1 of \pageref{LastPage}.
\end{document}
TEX
build -pdf mdpi-packages.tex "pdfLaTeX could not load the packages MDPI's class loads"
if grep -q -E '[0-9]+pk>' mdpi-packages.log; then
  fail "the MDPI package set embedded bitmap fonts: $(grep -o -E '[a-z0-9]+\.[0-9]+pk' mdpi-packages.log | sort -u | tr '\n' ' ')"
fi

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
