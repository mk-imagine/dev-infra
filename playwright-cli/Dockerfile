FROM node:24-bookworm-slim

ENV DEBIAN_FRONTEND=noninteractive

# Bump to the latest release on https://www.npmjs.com/package/@playwright/cli.
# Each release pins its own Chromium build, so the weekly "Check Playwright CLI
# version" workflow fails while a newer release exists: a stale pin is a stale
# browser.
ARG PLAYWRIGHT_CLI_VERSION=0.1.25

# Browsers live outside any home directory: the host shim gives every container
# a tmpfs home, which would hide anything installed under ~/.cache.
ENV PLAYWRIGHT_BROWSERS_PATH=/ms-playwright

# 1. Playwright CLI
RUN npm install -g "@playwright/cli@${PLAYWRIGHT_CLI_VERSION}" \
    && npm cache clean --force

# 2. Chromium and the system libraries it needs. The CLI drives full Chromium
#    even when headless, so the separate headless shell is not installed.
RUN playwright-cli install-browser chromium --no-shell --with-deps \
    && rm -rf /var/lib/apt/lists/*

# 3. devuser with UID 1000. The base image's "node" user already holds UID
#    1000, so it is renamed rather than joined by a second user.
RUN usermod -l devuser -d /home/devuser -m node && groupmod -n devuser node

# 4. The helpers the host shim calls, the passkey script every page loads (see
#    PLAYWRIGHT_MCP_INIT_SCRIPT below), and a fixed path to the CLI's own skill
#    for the host's sync script to copy out of this exact image.
COPY pw-exec.sh /usr/local/bin/pw-exec
COPY pw-fill-secret.js /usr/local/bin/pw-fill-secret
COPY pw-passkey-answer.js /usr/local/bin/pw-passkey-answer
COPY pw-idle-watchdog.sh /usr/local/bin/pw-idle-watchdog
COPY pw-passkey.js /opt/playwright-cli/pw-passkey.js
RUN chmod 755 /usr/local/bin/pw-exec /usr/local/bin/pw-fill-secret /usr/local/bin/pw-passkey-answer \
        /usr/local/bin/pw-idle-watchdog \
    && chmod 644 /opt/playwright-cli/pw-passkey.js \
    && mkdir -p /opt/playwright-cli \
    && ln -s /usr/local/lib/node_modules/@playwright/cli/skills/playwright-cli /opt/playwright-cli/skill

# CLI settings, as environment variables because those outrank any
# cli.config.json the CLI finds:
#   NO_UPDATE_NOTIFIER         no "npm install -g" upgrade advice for the agent
#   PLAYWRIGHT_MCP_BROWSER     the Chromium installed above
#   PLAYWRIGHT_MCP_FILE_PATHS  print absolute paths, which the host can open
#                              because the shim mounts the output directory at
#                              the same path inside and out
#   PLAYWRIGHT_MCP_INIT_SCRIPT runs pw-passkey.js in every page before the
#                              page's own scripts: it holds passkey requests,
#                              which would otherwise freeze the page, for a host
#                              helper to answer through pw-passkey-answer
ENV NO_UPDATE_NOTIFIER=1 \
    PLAYWRIGHT_MCP_BROWSER=chromium \
    PLAYWRIGHT_MCP_FILE_PATHS=absolute \
    PLAYWRIGHT_MCP_INIT_SCRIPT=/opt/playwright-cli/pw-passkey.js

WORKDIR /home/devuser

# Start as root: dev-entrypoint steps down to devuser on a normal Docker host
# and stays root under rootless Docker, where root is the host user who owns
# the mounted files ("User inside containers" in CLAUDE.md).
COPY --chmod=755 dev-entrypoint /usr/local/bin/dev-entrypoint
ENV HOME=/home/devuser
USER root
# Node's docker-entrypoint.sh, which the base image ran, still runs after it.
ENTRYPOINT ["/usr/local/bin/dev-entrypoint", "docker-entrypoint.sh"]

# Exits after PW_IDLE_TIMEOUT seconds (default two hours) with no pw-exec call.
# The shim runs every container with --rm, so exiting also removes it.
CMD ["pw-idle-watchdog"]
