# py-sci-jupyter-torch-latex

Thin derived image of `py-sci-jupyter-torch` that bakes LaTeX-specific
devcontainer configuration into image metadata. With the `latex-distro`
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
    // Fills the TeX volume from the pinned latex-distro image, once (a copy of
    // dev-infra's scripts/drop-stale-container.sh; root README, "Read-only
    // from a pinned image").
    "initializeCommand": "sh .devcontainer/drop-stale-container.sh '${localWorkspaceFolder}'",
    "mounts": [
        "type=volume,source=latex-distro-<digest>,target=/opt/TinyTeX,readonly,volume-nocopy,volume-label=fill-from=ghcr.io/mk-imagine/latex-distro@sha256:<digest>:/opt/TinyTeX"
    ],
    "remoteUser": "devuser"
}
```

The `remoteEnv` and `customizations` keys are inherited from the image; the
repository declares the TeX volume and the script that fills it (host-side,
and pinned per repository) plus whatever is project-specific.
