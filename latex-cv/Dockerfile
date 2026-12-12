# latex-cv — LaTeX with TeX baked in, for a separate, private repository's CV
# and resume ("the CV repository" below).
#
# Every other LaTeX image here runs latex-distro's TinyTeX, mounted read-only.
# This one predates that mount and bakes the TeX in instead, for the same
# reason: a different package revision can move a line break. The resume has a
# hard two-page limit that its CI checks, so that repository needs its machine
# and its CI to typeset with identical TeX. Here the TeX is part of the image,
# and the consumer pins the image by digest: both run the same bytes, and an
# update reaches them only as a pin change its CI can check.
#
# The TinyTeX is latex-distro's, copied rather than installed (same installer,
# same package list), plus the packages in latex_packages.txt. Do NOT mount
# anything at /opt/TinyTeX on this image: it would hide the baked TeX.
#
# Two parents, so both cascade here: latex-distro (the TeX) and latex-runtime
# (the runtime, which ends as root and steps down in dev-entrypoint).
FROM ghcr.io/mk-imagine/latex-distro:latest AS tinytex

FROM ghcr.io/mk-imagine/latex-runtime:latest

# COPY --from sets root ownership unless told otherwise. devuser owns it, so
# tlmgr below runs as devuser.
COPY --from=tinytex --chown=1000:1000 /opt/TinyTeX /opt/TinyTeX
COPY latex_packages.txt /tmp/latex-packages.txt

USER devuser

# latex-runtime puts /opt/TinyTeX/bin/current on PATH; latex-distro's TinyTeX
# carries that symlink, and it is checked here, at build time.
#
# `tlmgr update --self` updates tlmgr alone, not latex-distro's packages:
# TeX package updates happen in one place, latex-distro (scripts/update-latex.sh
# rebuilds it from scratch), and reach this image through the cascade. An
# `--all` here would also skip packages split off upstream, which only
# latex-distro's list names (see nameref in latex-distro/latex_packages.txt).
# The self-update shares a layer with the install, as in
# latex-distro/Dockerfile: served from cache, it would leave a stale tlmgr to
# fail every install. Between TeX Live years it cannot work (tlmgr refuses to
# update 2026 from a 2027 repository), so the build fails loudly until
# latex-distro is rebuilt on the new year.
RUN set -- /opt/TinyTeX/bin/*-linux && \
    ln -sfn "$(basename "$1")" /opt/TinyTeX/bin/current && \
    tlmgr update --self && \
    sed 's/#.*//' /tmp/latex-packages.txt | \
    grep -v -E '(\.universal-darwin|^[[:space:]]*$)' | \
    xargs tlmgr install

# Start as root: dev-entrypoint, inherited from latex-runtime, steps down at run
# time ("User inside containers" in CLAUDE.md).
USER root
