# latex-runtime — the minimal image that builds LaTeX with latex-distro's TeX.
#
# Companion to latex-distro, which carries TinyTeX; this image is the minimal
# Debian base that RUNS LaTeX from it. Consuming devcontainers mount
# latex-distro's TinyTeX read-only at /opt/TinyTeX, pinned by digest (PATH
# already points at /opt/TinyTeX/bin/current below).
#
# Do NOT install a system texlive here — the TeX comes from the mount. tlmgr
# ships inside it, so nothing here can update it; latex-cv, built on this
# image, runs `tlmgr update --self` on its own copy.
FROM debian:12-slim

ENV DEBIAN_FRONTEND=noninteractive

# Runtime dependencies for XeLaTeX/LuaLaTeX + latexmk + on-demand tlmgr installs:
#   perl            — latexmk is a Perl script
#   libfontconfig1  — XeLaTeX fails to start without it (fontspec / OpenType)
#   fontconfig      — font lookup for XeLaTeX and LuaLaTeX (fc-cache)
#   gnupg           — tlmgr verified downloads
#   wget            — tlmgr package downloader
#   ca-certificates — HTTPS for tlmgr / CTAN
#   curl            — the global gitignore download in a consuming dev
#                     container's postCreateCommand (README, "Global
#                     gitignore"). Without it that command exits 127, and Dev
#                     Containers skips every lifecycle command after it.
#   git             — devcontainer / source hygiene
#   python3         — utility scripts (e.g. aux-file cleanup)
#   poppler-utils   — inspecting the PDF that was just built. latexmk exits 0 on
#                     plenty of visually broken output: a frame whose text runs
#                     off the slide, a float shoved onto its own page, a missing
#                     glyph rendered as a blank. Nothing in TinyTeX can read a
#                     PDF back, so without this the only way to look at output
#                     is to copy it out of the container. Provides pdftoppm and
#                     pdftocairo (render pages to PNG), pdfinfo (page count and
#                     size, cheap enough to assert on in a build script), and
#                     pdftotext (grep the rendered text).
#   ghostscript     — EPS figures. pdfLaTeX converts an .eps file to PDF by
#                     running repstopdf from the mounted TeX, and repstopdf
#                     calls gs, which TinyTeX does not ship. Without it the
#                     build stops at "File `<name>-eps-converted-to.pdf' not
#                     found". Some publisher classes put an EPS logo on every
#                     title page (MDPI's mdpi.cls does), so without gs no
#                     document in that class builds at all.
RUN apt-get update && apt-get install -y --no-install-recommends \
        perl \
        libfontconfig1 \
        fontconfig \
        gnupg \
        wget \
        curl \
        ca-certificates \
        git \
        python3 \
        poppler-utils \
        ghostscript \
    && rm -rf /var/lib/apt/lists/*

# UID 1000 user, the usual owner of a bind-mounted repository (and of
# latex-distro's TinyTeX).
RUN useradd -m -u 1000 devuser

# Make the mounted TinyTeX's binaries discoverable.
ENV PATH="/opt/TinyTeX/bin/current:${PATH}"

USER devuser
WORKDIR /home/devuser

# Start as root: dev-entrypoint steps down to devuser on a normal Docker host
# and stays root under rootless Docker, where root is the host user who owns
# the mounted files ("User inside containers" in CLAUDE.md).
COPY --chmod=755 dev-entrypoint /usr/local/bin/dev-entrypoint
ENV HOME=/home/devuser
USER root
ENTRYPOINT ["/usr/local/bin/dev-entrypoint"]
# Setting ENTRYPOINT clears the CMD inherited from the base image.
CMD ["bash"]
