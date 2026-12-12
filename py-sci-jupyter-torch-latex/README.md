# py-sci-jupyter-torch-latex

Thin derived image of `py-sci-jupyter-torch` that bakes LaTeX-specific
devcontainer configuration into image metadata. With the `latex-sidecar`
TeX mounted by the consuming repository, it gives a fully-wired LaTeX
editing environment with little duplicated config.

## What it provides

Via a `devcontainer.metadata` LABEL (inherited by any `devcontainer.json`
that references this image):

- **PATH**: `/opt/TinyTeX/bin/current` prepended
- **VS Code extensions**: `James-Yu.latex-workshop`, `tecosaur.latex-utilities`
- **LaTeX Workshop settings**: build via `latexmk`, output to `<dir>/build`,
  auto-build on save, PDF in tab, conservative auto-clean.

The TeX itself is not in the label: the repository mounts it, pinned by digest.

## Build & publish

```bash
docker build -t ghcr.io/mk-imagine/py-sci-jupyter-torch-latex:latest .
docker push ghcr.io/mk-imagine/py-sci-jupyter-torch-latex:latest
```

## Use in a devcontainer

```jsonc
{
    "name": "my-latex-repo",
    "image": "ghcr.io/mk-imagine/py-sci-jupyter-torch-latex:latest",
    // Docker never pulls a mounted image.
    "initializeCommand": "docker pull -q ghcr.io/mk-imagine/latex-sidecar@sha256:<digest>",
    "mounts": [
        "type=image,source=ghcr.io/mk-imagine/latex-sidecar@sha256:<digest>,target=/opt/TinyTeX,image-subpath=opt/staging/TinyTeX"
    ],
    "remoteUser": "devuser"
}
```

The `remoteEnv` and `customizations` keys are inherited from the image; the
repository declares the TeX mount and its pull (host-side, and pinned per
repository) plus whatever is project-specific.
