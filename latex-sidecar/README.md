# latex-sidecar (TinyTeX)

This image is part of the `dev-infra` project. It carries a TinyTeX
installation at `/opt/staging/TinyTeX`, which a repository mounts read-only
straight from the image, pinned by digest. Nothing runs the image itself.

## Use in a dev container

In the repository's `devcontainer.json`:

```json
"mounts": [
    "type=image,source=ghcr.io/mk-imagine/latex-sidecar@sha256:<digest>,target=/opt/TinyTeX,image-subpath=opt/staging/TinyTeX"
],
"remoteEnv": {
    "PATH": "/opt/TinyTeX/bin/current:${containerEnv:PATH}"
}
```

Docker does not pull a mounted image, so `docker pull` the reference first (in
`initializeCommand`). Packages cannot be installed into this tree; add them to
`latex_packages.txt` instead.

To list what is installed:

```bash
docker run --rm ghcr.io/mk-imagine/latex-sidecar@sha256:<digest> \
  /opt/staging/TinyTeX/bin/current/tlmgr list --only-installed
```

## Interface Contract
- **Mount Point**: `/opt/TinyTeX`, read-only
- **Binary Path**: `/opt/TinyTeX/bin/current` (architecture-agnostic symlink, made at build time)
- **Caches and generated fonts**: `~/.texlive<year>/texmf-var` in the container's home
