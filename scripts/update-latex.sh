#!/bin/sh
# update-latex.sh: bring every LaTeX image, and this machine's latex-shared
# volume, up to today's TeX Live.
#
# TeX package updates happen in one place: a from-scratch latex-sidecar build,
# which installs TinyTeX and every package in latex-sidecar/latex_packages.txt
# from today's TeX Live (a new TeX Live year included, once TinyTeX ships it).
# This script:
#
#   1. Dispatches build-latex-sidecar.yml and build-latex-base.yml on main. A
#      manual run of either rebuilds from scratch, and both cascade to latex-cv.
#   2. Waits for both, then for the latex-cv build they start.
#   3. Pulls the new images.
#   4. Updates the latex-shared volume in place: `tlmgr update --self --all`,
#      then the sidecar's package list, which names packages split off upstream
#      that `update --all` skips (nameref). Packages a project installed into the
#      volume itself stay. tlmgr cannot update one TeX Live year from the next
#      year's repository, so a volume on an older year stops here, naming the
#      containers that hold it, until --recreate-volume repopulates it.
#   5. Prints the digests to pin. Repositories that mount latex-sidecar read-only,
#      or pin latex-cv (the CV repository), get the new TeX only when their pin
#      changes; the CV repository's CI checks it.
#
# Usage: scripts/update-latex.sh [--local] [--recreate-volume]
#
#   --local            Skip steps 1 and 2: pull and refresh this machine only,
#                      after a run elsewhere already published the images.
#   --recreate-volume  Delete the volume and repopulate it from the new sidecar,
#                      as a new TeX Live year requires. Docker refuses while any
#                      container, stopped ones included, uses the volume; remove
#                      them first (a devcontainer is recreated when reopened, and
#                      reinstalls any extra packages its setup script adds).
#
# LATEX_VOLUME names a volume other than latex-shared. Runs on the host with
# gh (signed in) and docker, and installs nothing.
set -eu

REGISTRY=ghcr.io/mk-imagine
VOLUME=${LATEX_VOLUME:-latex-shared}
ROOT=$(cd "$(dirname "$0")/.." && pwd)
LIST="$ROOT/latex-sidecar/latex_packages.txt"

local_only=
recreate=
for arg in "$@"; do
  case "$arg" in
    --local) local_only=1 ;;
    --recreate-volume) recreate=1 ;;
    -h|--help) sed -n '2,/^set -eu/{/^set -eu/d;s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
    *) echo "unknown option: $arg (see --help)" >&2; exit 2 ;;
  esac
done

say() { printf '==> %s\n' "$*"; }
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }

command -v docker >/dev/null 2>&1 || fail "docker is not on PATH"
docker info >/dev/null 2>&1 || fail "the Docker daemon is not running"
[ -r "$LIST" ] || fail "$LIST is not readable"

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
  sidecar_before=$(newest_run build-latex-sidecar.yml)
  base_before=$(newest_run build-latex-base.yml)
  say "dispatching from-scratch builds of latex-sidecar and latex-base on main"
  gh workflow run -R "$REPO" build-latex-sidecar.yml --ref main >/dev/null
  gh workflow run -R "$REPO" build-latex-base.yml --ref main >/dev/null
  run_sidecar=$(await_run build-latex-sidecar.yml "$sidecar_before")
  run_base=$(await_run build-latex-base.yml "$base_before")
  watch_run "$run_sidecar" "latex-sidecar"
  watch_run "$run_base" "latex-base"

  # Each parent's trigger-children dispatched a latex-cv build as it finished.
  # The newer of the two started after both parents were published, so it is the
  # one that matters; the other may have been superseded while it waited.
  tries=0
  while :; do
    count=$(gh run list -R "$REPO" --workflow build-latex-cv.yml --event workflow_dispatch --limit 10 \
      --json databaseId -q "[.[] | select(.databaseId > $cv_before)] | length")
    [ "$count" -ge 2 ] && break
    tries=$((tries + 1))
    [ "$tries" -lt 60 ] || fail "latex-sidecar and latex-base finished, but fewer than 2 latex-cv builds started"
    sleep 5
  done
  run_cv=$(gh run list -R "$REPO" --workflow build-latex-cv.yml --event workflow_dispatch --limit 10 \
    --json databaseId -q "[.[] | select(.databaseId > $cv_before) | .databaseId] | max")
  watch_run "$run_cv" "latex-cv (on both new parents)"
fi

# ---------------------------------------------------------------------------
# Step 3: pull.
# ---------------------------------------------------------------------------

for image in latex-sidecar latex-base latex-cv; do
  say "pulling $REGISTRY/$image:latest"
  docker pull -q "$REGISTRY/$image:latest" >/dev/null
done

# ---------------------------------------------------------------------------
# Step 4: the volume.
# ---------------------------------------------------------------------------

populate() {
  say "filling $VOLUME from the new latex-sidecar"
  docker run --rm -v "$VOLUME:/opt/TinyTeX" "$REGISTRY/latex-sidecar:latest" >/dev/null
}

# The TeX Live year a `tex --version` banner names: "TeX 3.14... (TeX Live 2026)".
year_of() { sed -n '1s/.*TeX Live \([0-9][0-9]*\).*/\1/p'; }

if [ -n "$recreate" ] && docker volume inspect "$VOLUME" >/dev/null 2>&1; then
  holders=$(docker ps -a --filter "volume=$VOLUME" --format '{{.Names}} ({{.Status}})' | sed 's/^/  /')
  if [ -n "$holders" ]; then
    printf 'These containers use %s, so Docker will not delete it:\n%s\n' "$VOLUME" "$holders" >&2
    fail "remove them (docker rm <name>), then re-run with --recreate-volume"
  fi
  say "deleting $VOLUME"
  docker volume rm "$VOLUME" >/dev/null
fi

if ! docker volume inspect "$VOLUME" >/dev/null 2>&1; then
  populate
else
  have=$(docker run --rm -v "$VOLUME:/opt/TinyTeX" "$REGISTRY/latex-base:latest" tex --version | year_of)
  want=$(docker run --rm --entrypoint /bin/sh "$REGISTRY/latex-sidecar:latest" \
    -c 'set -- /opt/staging/TinyTeX/bin/*/tex; "$1" --version' | year_of)
  [ -n "$have" ] && [ -n "$want" ] || fail "could not read the TeX Live year of $VOLUME or of the sidecar"
  if [ "$have" != "$want" ]; then
    holders=$(docker ps -a --filter "volume=$VOLUME" --format '{{.Names}} ({{.Status}})' | sed 's/^/  /')
    printf '%s holds TeX Live %s and the new sidecar has %s; tlmgr cannot update across years.\n' \
      "$VOLUME" "$have" "$want" >&2
    [ -z "$holders" ] || printf 'Containers using %s (remove them first):\n%s\n' "$VOLUME" "$holders" >&2
    fail "re-run with --recreate-volume to repopulate it"
  fi
  say "updating $VOLUME in place (TeX Live $have)"
  # The list's filtering matches latex-sidecar/Dockerfile's. `tlmgr install`
  # skips what is already present, so this adds only what the list gained.
  docker run --rm -v "$VOLUME:/opt/TinyTeX" -v "$LIST:/tmp/latex-packages.txt:ro" \
    "$REGISTRY/latex-base:latest" sh -c '
      set -eu
      tlmgr update --self --all
      sed "s/#.*//" /tmp/latex-packages.txt \
        | grep -v -E "(\.universal-darwin|^[[:space:]]*$)" \
        | xargs tlmgr install
    ' >/dev/null
fi

# ---------------------------------------------------------------------------
# Step 5: what to pin.
# ---------------------------------------------------------------------------

say "published digests (repositories pin latex-sidecar, or latex-cv, in their devcontainer.json):"
for image in latex-sidecar latex-base latex-cv; do
  printf '  %s\n' "$(docker image inspect --format '{{index .RepoDigests 0}}' "$REGISTRY/$image:latest")"
done
