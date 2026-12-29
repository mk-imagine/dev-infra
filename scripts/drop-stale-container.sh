#!/bin/sh
# initializeCommand: gets this folder's dev container ready to open from what
# its devcontainer.json names, on the host, before Dev Containers looks for one.
#
# 1. Pulls each image the config runs, mounts with "type=image" or fills a
#    volume from (2) that this machine lacks. Docker pulls the image a container
#    runs, never one it mounts, so without this the container cannot be created
#    ("No such image").
# 2. Fills each volume the config mounts with a "fill-from" label, once, from
#    the image and the path in it that the label names:
#
#      type=volume,source=<name>,target=<dir>,readonly,volume-nocopy,volume-label=fill-from=<image>@sha256:<digest>:<path>
#
#    The TeX comes this way, not as a "type=image" mount: Docker loses an image
#    mount when its engine restarts (an OrbStack upgrade or restart, a reboot),
#    and the container then fails to start ("cannot access path .../merged/...")
#    or, without image-subpath, starts with the mount empty (moby/moby#50999).
#    A volume is attached anew at every start. A volume is filled only once, so
#    the label must pin the image by digest and the volume's name must contain
#    that digest: a new pin then fills a new volume, and repositories with the
#    same pin share one. A name and a label that disagree, or a volume whose
#    label names another image than the config, stop the open rather than serve
#    old files under a new pin. A volume is filled until its marker says so,
#    also one that Dev Containers created empty ("volume-nocopy" keeps the
#    container image's own files out of it). The image needs sh, cp, find and
#    flock (Debian has them).
#    "docker volume ls --filter label=fill-from" lists the volumes; remove one
#    no container uses with "docker volume rm".
# 3. Removes the folder's container when it no longer runs the image "image"
#    names, or mounts other images or filled volumes than the config does, so
#    the open that follows creates a fresh one.
#
# Dev Containers reuses an existing container after "image" or "mounts" change,
# and says nothing. Images are compared by ID as this machine has them: that
# catches a changed digest pin, and a tag such as :latest that something on this
# machine has pulled again since. Mounted images and filled volumes are compared
# by name, so pin images by digest. A tag is never pulled again, so it moves
# only when you pull it.
#
# Removing the container discards only what lives inside it; the repository is a
# bind mount. If an image cannot be pulled (offline), the old container stays,
# rather than leave nothing to open. Needs sh and docker on the host, so it does
# not run under Windows cmd.exe.
#
#   "initializeCommand": "sh .devcontainer/drop-stale-container.sh '${localWorkspaceFolder}'"
#
# A second argument names another config in the folder, such as
# .devcontainer/devcontainer.local.json. A config that builds its image
# ("build") has no "image" line, so only its mounts are compared.
set -eu

folder=$1
config="$folder/${2:-.devcontainer/devcontainer.json}"
settings=$(sed 's#^[[:space:]]*//.*##' "$config")
image=$(printf '%s\n' "$settings" | sed -n 's/^[[:space:]]*"image":[[:space:]]*"\([^"]*\)".*/\1/p')
if [ -z "$image" ] && ! printf '%s\n' "$settings" | grep -q '"build"[[:space:]]*:'; then
  echo "drop-stale-container: no \"image\" line in $config" >&2
  exit 1
fi
# The images the config mounts, one reference per line, sorted.
mounted=$(printf '%s\n' "$settings" | grep -o '"[^"]*type=image[^"]*"' | tr -d '"' | tr ',' '\n' \
  | sed -n -e 's/^source=//p' -e 's/^src=//p' | sort)
# The volumes the config fills, one "<volume> <image>:<path>" per line, sorted.
fills=$(printf '%s\n' "$settings" | grep -o '"[^"]*type=volume[^"]*"' | tr -d '"' | while IFS= read -r m; do
  vol='' from=''
  for f in $(printf '%s\n' "$m" | tr ',' ' '); do
    # "(pattern)": macOS's sh (bash 3.2) cannot parse "pattern)" inside $( ).
    case $f in
      (source=* | src=*) vol=${f#*=} ;;
      (volume-label=fill-from=*) from=${f#volume-label=fill-from=} ;;
    esac
  done
  [ -z "$from" ] || printf '%s %s\n' "$vol" "$from"
done | sort)

for ref in $image $mounted $(printf '%s\n' "$fills" | sed -n 's/^[^ ]* \(.*\):[^:]*$/\1/p'); do
  docker image inspect "$ref" >/dev/null 2>&1 && continue
  if ! docker pull -q "$ref" >/dev/null 2>&1; then
    echo "drop-stale-container: cannot pull $ref; keeping the existing container" >&2
    exit 0
  fi
done

printf '%s\n' "$fills" | while read -r vol from; do
  [ -n "$vol" ] || continue
  img=${from%:*} path=${from##*:}
  case $path in
    /*) ;;
    *) echo "drop-stale-container: fill-from=$from names no absolute path in the image" >&2; exit 1 ;;
  esac
  case $img in
    *@sha256:*) digest=${img##*@sha256:} ;;
    *) echo "drop-stale-container: fill-from=$from does not pin its image by digest (@sha256:...)" >&2; exit 1 ;;
  esac
  case $vol in
    *"$digest"*) ;;
    *) echo "drop-stale-container: volume $vol is not named after the digest its label pins" \
      "($digest); change the name and the label together" >&2; exit 1 ;;
  esac
  if had=$(docker volume inspect -f '{{index .Labels "fill-from"}}' "$vol" 2>/dev/null); then
    if [ "$had" != "$from" ]; then
      echo "drop-stale-container: volume $vol holds ${had:-no fill-from label}, not $from;" \
        "give the mount a new volume name for the new pin" >&2
      exit 1
    fi
  else
    docker volume create --label "fill-from=$from" "$vol" >/dev/null
  fi
  # Copies into the volume once: the lock makes a second open wait for the
  # first, and the marker, written last, makes an interrupted copy start over.
  docker run --rm --user 0 --network none --entrypoint sh \
    --mount "type=volume,source=$vol,target=/fill" "${from%:*}" -c '
      exec 9>/fill/.lock && flock 9
      [ ! -e /fill/.filled ] || exit 0
      echo "drop-stale-container: filling volume $2 from $3 (once)"
      find /fill -mindepth 1 ! -name .lock -delete
      cp -a "$1/." /fill/ && touch /fill/.filled' sh "$path" "$vol" "$from"
done

# Only containers made from this config: a folder can have others (another
# devcontainer.*.json), which this one must not remove.
containers=$(docker ps -aq --filter "label=devcontainer.local_folder=$folder" \
  --filter "label=devcontainer.config_file=$config")
[ -n "$containers" ] || exit 0  # none yet: the open creates one

want=
[ -z "$image" ] || want=$(docker image inspect -f '{{.Id}}' "$image")
filled=$(printf '%s\n' "$fills" | sed -n 's/^\([^ ]*\) .*/\1/p')

layers() { docker image inspect -f '{{range .RootFS.Layers}}{{.}} {{end}}' "$1"; }

for id in $containers; do
  stale=
  have=$(docker inspect -f '{{.Image}}' "$id")
  if [ -n "$want" ] && [ "$have" != "$want" ]; then
    stale="does not run $image"
    # Dev Containers runs features, or a Linux host's UID update, on an image it
    # builds on top (vsc-...). That one is current if it starts with the image's layers.
    case "$(docker inspect -f '{{.Config.Image}}' "$id")" in
      vsc-*) case "$(layers "$have")" in "$(layers "$want")"*) stale= ;; esac ;;
    esac
  fi
  have_mounted=$(docker inspect -f '{{range .HostConfig.Mounts}}{{if eq (printf "%s" .Type) "image"}}{{println .Source}}{{end}}{{end}}' "$id" \
    | sed '/^$/d' | sort)
  [ "$have_mounted" = "$mounted" ] || stale="${stale:+$stale, and }does not mount the images the config names"
  # Of the volumes it mounts, the filled ones (Dev Containers adds its own).
  have_filled=$(docker inspect -f '{{range .HostConfig.Mounts}}{{if eq (printf "%s" .Type) "volume"}}{{println .Source}}{{end}}{{end}}' "$id" \
    | sed '/^$/d' | while IFS= read -r vol; do
      [ -z "$(docker volume inspect -f '{{index .Labels "fill-from"}}' "$vol" 2>/dev/null)" ] || echo "$vol"
    done | sort)
  [ "$have_filled" = "$filled" ] || stale="${stale:+$stale, and }does not mount the filled volumes the config names"
  [ -n "$stale" ] || continue
  echo "drop-stale-container: $(docker inspect -f '{{.Name}}' "$id" | tr -d /) $stale; removing it"
  docker rm -f "$id" >/dev/null
done
