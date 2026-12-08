FROM ghcr.io/mk-imagine/r-stats-base:latest

COPY r-packages.txt /tmp/
COPY install.R /tmp/

USER devuser
RUN Rscript /tmp/install.R

# Start as root, like r-stats-base: its dev-entrypoint steps down at run time.
USER root
