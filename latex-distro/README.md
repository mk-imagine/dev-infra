# latex-distro (TinyTeX)

This image is part of the `dev-infra` project. It carries a TinyTeX
installation at `/opt/TinyTeX`, which a repository mounts read-only, pinned
by digest, from a volume filled once from the image. Nothing runs the image
itself.

## Use in a dev container

In the repository's `devcontainer.json`:

```json
"initializeCommand": "sh .devcontainer/drop-stale-container.sh '${localWorkspaceFolder}'",
"mounts": [
    "type=volume,source=latex-distro-<digest>,target=/opt/TinyTeX,readonly,volume-nocopy,volume-label=fill-from=ghcr.io/mk-imagine/latex-distro@sha256:<digest>:/opt/TinyTeX"
],
"remoteEnv": {
    "PATH": "/opt/TinyTeX/bin/current:${containerEnv:PATH}"
}
```

`.devcontainer/drop-stale-container.sh` is a byte-for-byte copy of the
repository root's `scripts/drop-stale-container.sh`: it pulls this image and
fills the volume, once. Not a `type=image` mount: Docker loses those when its
engine restarts (moby/moby#50999). See the root README, *Read-only from a
pinned image* and *Undoing the volume*. Packages cannot be installed into this
tree; add them to `latex_packages.txt` instead.

To list what is installed:

```bash
docker run --rm ghcr.io/mk-imagine/latex-distro@sha256:<digest> \
  /opt/TinyTeX/bin/current/tlmgr list --only-installed
```

## Interface Contract
- **Mount Point**: `/opt/TinyTeX`, read-only
- **Binary Path**: `/opt/TinyTeX/bin/current` (architecture-agnostic symlink, made at build time)
- **Caches and generated fonts**: `~/.texlive<year>/texmf-var` in the container's home
