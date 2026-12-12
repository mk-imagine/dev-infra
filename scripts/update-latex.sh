#!/bin/sh
# update-latex.sh: bring every LaTeX image up to today's TeX Live.
#
# TeX package updates happen in one place: a from-scratch latex-distro build,
# which installs TinyTeX and every package in latex-distro/latex_packages.txt
# from today's TeX Live (a new TeX Live year included, once TinyTeX ships it).
# This script:
#
#   1. Dispatches build-latex-distro.yml and build-latex-runtime.yml on main. A
#      manual run of either rebuilds from scratch, and both cascade to latex-cv.
#   2. Waits for both, then for the latex-cv build they start.
#   3. Pulls the new images.
#   4. Prints the digests to pin. Repositories that mount latex-distro
#      read-only, or pin latex-cv (the CV repository), get the new TeX only
#      when their pin changes; the CV repository's CI checks it.
#
# Usage: scripts/update-latex.sh [--local]
#
#   --local  Skip steps 1 and 2: pull this machine's images only, after a run
#            elsewhere already published them.
#
# Runs on the host with gh (signed in) and docker, and installs nothing.
set -eu

REGISTRY=ghcr.io/mk-imagine
ROOT=$(cd "$(dirname "$0")/.." && pwd)

local_only=
for arg in "$@"; do
  case "$arg" in
    --local) local_only=1 ;;
    -h|--help) sed -n '2,/^set -eu/{/^set -eu/d;s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
    *) echo "unknown option: $arg (see --help)" >&2; exit 2 ;;
  esac
done

say() { printf '==> %s\n' "$*"; }
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }

command -v docker >/dev/null 2>&1 || fail "docker is not on PATH"
docker info >/dev/null 2>&1 || fail "the Docker daemon is not running"

# ---------------------------------------------------------------------------
# Steps 1 and 2: rebuild in CI.
# ---------------------------------------------------------------------------

# Highest run ID of a workflow's manual runs, or 0. IDs only grow, so a run with
# a higher ID started after this call; no clock is compared.
newest_run() {
  gh run list -R "$REPO" --workflow "$1" --event workflow_dispatch --limit 1 \
    --json databaseId -q '.[0].databaseId // 0'
}

# Waits for the first manual run of workflow $1 with an ID above $2 and prints
# its ID. A dispatched run takes a few seconds to appear.
await_run() {
  tries=0
  while :; do
    id=$(gh run list -R "$REPO" --workflow "$1" --event workflow_dispatch --limit 10 \
      --json databaseId -q "[.[] | select(.databaseId > $2) | .databaseId] | min // empty")
    [ -n "$id" ] && { echo "$id"; return; }
    tries=$((tries + 1))
    [ "$tries" -lt 60 ] || fail "no run of $1 appeared within 5 minutes"
    sleep 5
  done
}

# Waits for run $1 to finish; fails unless it succeeded.
watch_run() {
  url=$(gh run view -R "$REPO" "$1" --json url -q .url)
  say "waiting for $2: $url"
  gh run watch -R "$REPO" "$1" --exit-status --interval 20 >/dev/null 2>&1 \
    || fail "$2 did not succeed: $url"
}

if [ -z "$local_only" ]; then
  command -v gh >/dev/null 2>&1 || fail "gh is not on PATH"
  REPO=$(cd "$ROOT" && gh repo view --json nameWithOwner -q .nameWithOwner)

  cv_before=$(newest_run build-latex-cv.yml)
  distro_before=$(newest_run build-latex-distro.yml)
  runtime_before=$(newest_run build-latex-runtime.yml)
  say "dispatching from-scratch builds of latex-distro and latex-runtime on main"
  gh workflow run -R "$REPO" build-latex-distro.yml --ref main >/dev/null
  gh workflow run -R "$REPO" build-latex-runtime.yml --ref main >/dev/null
  run_distro=$(await_run build-latex-distro.yml "$distro_before")
  run_runtime=$(await_run build-latex-runtime.yml "$runtime_before")
  watch_run "$run_distro" "latex-distro"
  watch_run "$run_runtime" "latex-runtime"

  # Each parent's trigger-children dispatched a latex-cv build as it finished.
  # The newer of the two started after both parents were published, so it is the
  # one that matters; the other may have been superseded while it waited.
  tries=0
  while :; do
    count=$(gh run list -R "$REPO" --workflow build-latex-cv.yml --event workflow_dispatch --limit 10 \
      --json databaseId -q "[.[] | select(.databaseId > $cv_before)] | length")
    [ "$count" -ge 2 ] && break
    tries=$((tries + 1))
    [ "$tries" -lt 60 ] || fail "latex-distro and latex-runtime finished, but fewer than 2 latex-cv builds started"
    sleep 5
  done
  run_cv=$(gh run list -R "$REPO" --workflow build-latex-cv.yml --event workflow_dispatch --limit 10 \
    --json databaseId -q "[.[] | select(.databaseId > $cv_before) | .databaseId] | max")
  watch_run "$run_cv" "latex-cv (on both new parents)"
fi

# ---------------------------------------------------------------------------
# Step 3: pull.
# ---------------------------------------------------------------------------

for image in latex-distro latex-runtime latex-cv; do
  say "pulling $REGISTRY/$image:latest"
  docker pull -q "$REGISTRY/$image:latest" >/dev/null
done

# ---------------------------------------------------------------------------
# Step 4: what to pin.
# ---------------------------------------------------------------------------

say "published digests (repositories pin latex-distro, or latex-cv, in their devcontainer.json):"
for image in latex-distro latex-runtime latex-cv; do
  printf '  %s\n' "$(docker image inspect --format '{{index .RepoDigests 0}}' "$REGISTRY/$image:latest")"
done
