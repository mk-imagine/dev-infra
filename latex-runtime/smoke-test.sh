#!/bin/sh
# Smoke test for latex-runtime. CI runs it inside the freshly built image,
# before anything is published:
#
#   docker run --rm --entrypoint /bin/sh \
#     -v "$PWD/latex-runtime/smoke-test.sh:/smoke-test.sh:ro" <image> /smoke-test.sh
#
# The same command works locally against an image built with
# `docker build -t latex-runtime:local`.
#
# It checks this image's own contract. TinyTeX is not in the image -- the
# repository mounts it from latex-distro -- so nothing here compiles LaTeX;
# that is latex-distro's smoke test.
set -eu

# CI starts this script as root (--entrypoint /bin/sh). Re-run it through the
# image's dev-entrypoint, as a real run starts, so the checks below run as the
# user the image steps down to: devuser on a normal Docker host.
if [ "$(id -u)" = 0 ] && [ -z "${SMOKE_VIA_ENTRYPOINT:-}" ]; then
  SMOKE_VIA_ENTRYPOINT=1 exec /usr/local/bin/dev-entrypoint /bin/sh "$0" "$@"
fi

fail() { echo "FAIL: $*" >&2; exit 1; }

# devuser is UID 1000, the usual owner of a bind-mounted repository.
# dev-entrypoint runs the command as devuser on a normal Docker host, and as root
# under rootless Docker, where root is the host user who owns the mounted files
# ("User inside containers" in CLAUDE.md).
read -r inside outside count </proc/self/uid_map
if [ "$inside $outside $count" = "0 0 4294967295" ]; then expect=1000; else expect=0; fi
[ "$(id -u)" = "$expect" ] || fail "running as UID $(id -u), expected $expect"
[ "$HOME" = /home/devuser ] || fail "HOME is $HOME, expected /home/devuser"

# Every tool the Dockerfile installs is on PATH.
for tool in perl fc-cache gpg wget curl git python3 pdftoppm pdftocairo pdfinfo pdftotext gs; do
  command -v "$tool" >/dev/null 2>&1 || fail "$tool is not on PATH"
done

# Consuming dev containers fetch the global gitignore over HTTPS with curl
# (README, "Global gitignore"). Checked without the network.
curl -V | grep -q -w https || fail "curl lacks HTTPS support"

# TinyTeX's binaries are found once the volume is mounted.
case ":$PATH:" in
  *:/opt/TinyTeX/bin/current:*) ;;
  *) fail "/opt/TinyTeX/bin/current is not on PATH ($PATH)" ;;
esac

# poppler reads a real PDF, not just exists: a missing shared library still
# passes `command -v` above and fails here. python3 writes a one-page PDF so no
# TeX is needed.
tmp=$(mktemp -d)
python3 - "$tmp/t.pdf" <<'PY'
import sys
content = b"BT /F1 24 Tf 20 40 Td (smoke-test) Tj ET"
objs = [
    b"<< /Type /Catalog /Pages 2 0 R >>",
    b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
    b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 100] /Contents 4 0 R"
    b" /Resources << /Font << /F1 5 0 R >> >> >>",
    b"<< /Length %d >>\nstream\n" % len(content) + content + b"\nendstream",
    b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
]
out = bytearray(b"%PDF-1.4\n")
offsets = []
for n, body in enumerate(objs, 1):
    offsets.append(len(out))
    out += b"%d 0 obj\n" % n + body + b"\nendobj\n"
xref = len(out)
out += b"xref\n0 %d\n0000000000 65535 f \n" % (len(objs) + 1)
out += b"".join(b"%010d 00000 n \n" % o for o in offsets)
out += b"trailer\n<< /Size %d /Root 1 0 R >>\nstartxref\n%d\n%%%%EOF\n" % (len(objs) + 1, xref)
open(sys.argv[1], "wb").write(out)
PY

pages=$(pdfinfo "$tmp/t.pdf" | awk '/^Pages:/ {print $2}')
[ "$pages" = 1 ] || fail "pdfinfo read '$pages' pages from a one-page PDF"
pdftotext "$tmp/t.pdf" - | grep -q smoke-test || fail "pdftotext did not extract the page text"
pdftoppm -png -r 36 "$tmp/t.pdf" "$tmp/page" || fail "pdftoppm exited non-zero"
set -- "$tmp"/page*.png
[ -s "$1" ] || fail "pdftoppm produced no PNG"

# Ghostscript converts an EPS file to PDF, as repstopdf from the mounted TeX asks
# it to when pdfLaTeX includes an .eps figure. A missing library or font still
# passes `command -v` above and fails here; pdftotext confirms the text arrived.
cat > "$tmp/t.eps" <<'EPS'
%!PS-Adobe-3.0 EPSF-3.0
%%BoundingBox: 0 0 120 40
/Helvetica findfont 12 scalefont setfont
10 15 moveto (eps-smoke-test) show
showpage
EPS
gs -q -dSAFER -dBATCH -dNOPAUSE -dEPSCrop -sDEVICE=pdfwrite -o "$tmp/eps.pdf" "$tmp/t.eps" \
  || fail "Ghostscript could not convert an EPS file to PDF"
pdftotext "$tmp/eps.pdf" - | grep -q eps-smoke-test || fail "the PDF Ghostscript wrote lacks the EPS file's text"

echo "ok: latex-runtime"
