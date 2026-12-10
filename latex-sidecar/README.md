# latex-sidecar (TinyTeX)

This image is part of the `dev-infra` project. It carries a TinyTeX
installation at `/opt/staging/TinyTeX`, which consumers get one of two ways:
copied into a Docker named volume (`latex-shared`), or mounted read-only
straight from the image.

## Usage

### 1. Initialize/Populate Volume
Run this once to populate the volume. It is idempotent; if the volume is already
populated, it will skip the copy.

```bash
docker build -t latex-init .
docker run --rm -v latex-shared:/opt/TinyTeX latex-init
```

### 2. Use in Dev Container
In your project's `devcontainer.json`:

```json
"mounts": [
    "source=latex-shared,target=/opt/TinyTeX,type=volume"
],
"remoteEnv": {
    "PATH": "/opt/TinyTeX/bin/current:${containerEnv:PATH}"
}
```

### 3. Or mount it read-only from a pinned image
No volume: the repository pins the sidecar by digest. Docker does not pull a
mounted image, so `docker pull` the reference first. Packages cannot be
installed into this tree; add them to `latex_packages.txt` instead.

```json
"mounts": [
    "type=image,source=ghcr.io/mk-imagine/latex-sidecar@sha256:<digest>,target=/opt/TinyTeX,image-subpath=opt/staging/TinyTeX"
],
"remoteEnv": {
    "PATH": "/opt/TinyTeX/bin/current:${containerEnv:PATH}"
}
```

For the volume, ensure your Dockerfile creates a user with UID 1000:
```dockerfile
RUN useradd -m -u 1000 devuser
```

## Interface Contract
- **Mount Point**: `/opt/TinyTeX`
- **Ownership**: UID 1000 (`devuser`)
- **Binary Path**: `/opt/TinyTeX/bin/current` (architecture-agnostic symlink, made at build time)
- **Caches and generated fonts**: the tree's `texmf-var` where it is writable, otherwise `~/.texlive<year>/texmf-var`
