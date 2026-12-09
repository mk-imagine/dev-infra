#!/bin/sh
# The @playwright/cli version pinned in playwright-cli/Dockerfile is npm's latest
# release.
#
# Each CLI release pins its own Chromium build, and the image runs that browser
# against arbitrary web pages with Chromium's own sandbox off (Playwright
# launches it with --no-sandbox; the container is the sandbox). A new release
# arrives with no commit here, so without this check the browser ages silently.
#
#   sh .github/scripts/check-playwright-cli-version.sh [Dockerfile]
set -eu

dockerfile=${1:-playwright-cli/Dockerfile}
registry=${NPM_REGISTRY:-https://registry.npmjs.org}

fail() {
  if [ "${GITHUB_ACTIONS:-}" = true ]; then echo "::error file=$dockerfile::$*"; else echo "FAIL: $*"; fi
}

[ -f "$dockerfile" ] && [ -r "$dockerfile" ] || { fail "$dockerfile is not a readable file"; exit 1; }

pinned=$(sed -n 's/^ARG PLAYWRIGHT_CLI_VERSION=//p' "$dockerfile")
[ -n "$pinned" ] || { fail "no ARG PLAYWRIGHT_CLI_VERSION line in $dockerfile"; exit 1; }

# Fetch as its own command, not at the head of a pipeline, so a failed request
# stops the script instead of comparing against an empty version.
manifest=$(curl -fsSL --retry 3 "$registry/@playwright%2fcli/latest")
latest=$(printf '%s' "$manifest" | jq -r '.version // empty')
[ -n "$latest" ] || { fail "read no version from $registry/@playwright%2fcli/latest"; exit 1; }

if [ "$pinned" != "$latest" ]; then
  fail "$dockerfile pins @playwright/cli $pinned; the latest release is $latest. Bump ARG PLAYWRIGHT_CLI_VERSION and let the build's smoke tests check it."
  exit 1
fi
echo "ok: @playwright/cli $pinned is the latest release"
