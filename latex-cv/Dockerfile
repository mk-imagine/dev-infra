# latex-cv — LaTeX with TeX baked in, for a separate, private repository's CV
# and resume ("the CV repository" below).
#
# Every other LaTeX image here runs TinyTeX from the latex-shared volume. A
# volume is filled once and then keeps whatever versions it was filled with, so
# a laptop's volume and a CI runner's fresh one can hold different package
# revisions, and a different revision can move a line break. The resume has a
# hard two-page limit that its CI checks, so that repository needs its machine
# and its CI to typeset with identical TeX. Here the TeX is part of the image,
# and the consumer pins the image by digest: both run the same bytes, and an
# update reaches them only as a pin change its CI can check.
#
# The TinyTeX is the sidecar's, copied rather than installed (same installer,
# same package list), plus the packages in latex_packages.txt. Do NOT mount
# latex-shared on this image: a volume at /opt/TinyTeX hides the baked TeX.
#
# Two parents, so both cascade here: latex-sidecar (the TeX) and latex-base (the
# runtime, which ends as root and steps down in dev-entrypoint).
FROM ghcr.io/mk-imagine/latex-sidecar:latest AS tinytex

FROM ghcr.io/mk-imagine/latex-base:latest

# COPY --from sets root ownership unless told otherwise. devuser owns it, as the
# sidecar's entrypoint makes it own the volume, so tlmgr below runs as devuser.
COPY --from=tinytex --chown=1000:1000 /opt/staging/TinyTeX /opt/TinyTeX
COPY latex_packages.txt /tmp/latex-packages.txt

USER devuser

# latex-base puts /opt/TinyTeX/bin/current on PATH; the sidecar's entrypoint
# makes that symlink in the volume, so here it is made once, at build time.
#
# `tlmgr update --self` updates tlmgr alone, not the sidecar's packages: TeX
# package updates happen in one place, the sidecar (scripts/update-latex.sh
# rebuilds it from scratch), and reach this image through the cascade. An
# `--all` here would also skip packages split off upstream, which only the
# sidecar's list names (see nameref in latex-sidecar/latex_packages.txt). The
# self-update shares a layer with the install, as in latex-sidecar/Dockerfile:
# served from cache, it would leave a stale tlmgr to fail every install.
# Between TeX Live years it cannot work (tlmgr refuses to update 2026 from a
# 2027 repository), so the build fails loudly until the sidecar is rebuilt on
# the new year.
RUN set -- /opt/TinyTeX/bin/*-linux && \
    ln -sfn "$(basename "$1")" /opt/TinyTeX/bin/current && \
    tlmgr update --self && \
    sed 's/#.*//' /tmp/latex-packages.txt | \
    grep -v -E '(\.universal-darwin|^[[:space:]]*$)' | \
    xargs tlmgr install

# Start as root: dev-entrypoint, inherited from latex-base, steps down at run
# time ("User inside containers" in CLAUDE.md).
USER root
