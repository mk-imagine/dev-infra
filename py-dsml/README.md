# py-dsml

Data-science / curriculum-authoring image. Parent: `py-sci-jupyter-torch-latex`.

Completes the notebook-authoring and headless-execution stack that the
`py-sci-*` chain does not carry, so a consuming repo can generate, execute,
and verify notebooks without installing anything at container start.

## Pinned to Google Colab

The notebooks this image executes run for students only in Google Colab, so
every Python package installed here that Colab also has carries Colab's exact
version: the libraries listed below, the Jupyter kernel stack inherited from
`py-sci-jupyter`, and every dependency. `requirements.txt` names packages and
explains why parity matters; the versions come from `colab-constraints.txt`.

- **Source.** Google publishes the `pip freeze` of Colab's runtimes in
  [`googlecolab/backend-info`](https://github.com/googlecolab/backend-info).
  `colab-pins.py update` turns the default CPU runtime's list into pip
  constraints. Its header records the source commit and Colab's Python version.
- **Build.** The Dockerfile installs `requirements.txt` plus every installed
  package Colab also has, all through the constraints, then runs `pip check`.
  The three files stay in the image under `/usr/local/share/py-dsml/`.
- **Smoke test.** `colab-pins.py verify` fails the build if any installed package
  that Colab pins differs from Colab's version. A different Python patch release
  is reported as a warning: the interpreter comes from `py-sci-base`.
- **Following Colab.** The weekly `check-colab-pins.yml` fails once Colab's
  default has moved on and lists what changed. To update, run
  `python3 py-dsml/colab-pins.py update` (in Docker, see `CLAUDE.md`), review
  the diff, and open a pull request; the build's smoke test checks the result.
  Consuming repos that pin `py-dsml` by digest move only when they re-pin.
- **Exceptions**, listed in the file's header:
  - Packages Colab builds itself or installs from git (such as `google-colab`)
    are dropped.
  - Versions Colab has that were never published on PyPI (such as
    `Mako 1.3.2.dev0`) are relaxed to the newest release at or below them.
  - Packages Colab doesn't have, such as `imagehash` and the `optuna` stack
    from `py-sci-jupyter-ml`, take whatever their ancestors or pip choose.

## What it adds

| Package | Why |
|---|---|
| `nbclient`, `nbformat` | Execute notebooks programmatically — the engine behind headless "run every notebook end-to-end" gates. Without these, no notebook can be executed outside the Jupyter UI. |
| `matplotlib`, `seaborn` | Plotting. `seaborn` also pulls the statistical-plot layer used for distribution and correlation figures. |
| `dill` | Serialization beyond `pickle` — lambdas, closures, and fitted-model bundles. |
| `pytest` | Verification cells and build-script tests. |
| `pillow` | Read back and measure rendered figures, and decode the training images CSC 509 feeds through torchvision. Already arrives as a `matplotlib` dependency; declared because figure scripts import it directly. Image decoding sits under computed results, one more reason the environment is pinned to Colab. |
| `torch`, `torchvision`, `torchaudio` (re-pinned) | Inherited from `py-sci-jupyter-torch` unpinned, and pinned here to Colab's CPU-runtime builds (`version+cpu`) from the PyTorch CPU index. The `+cpu` label exists only on that index, so a bad index fails the build instead of resolving PyPI's CUDA wheel. |
| `tensorboard` | CSC 509 notebooks log training with `torch.utils.tensorboard.SummaryWriter`; Colab preinstalls it. The smoke test also reads the event files back, which is how a gate capture re-plots curves the live `%tensorboard` view cannot store. |
| `gdown` | Fetches figures from Google Drive for the curriculum's `display_image()` helper. Colab preinstalls it; without it the execution gate stores an error message where each figure should be. |
| `imagehash` | Perceptual image hashing for the image-dedup leakage screen — catches near-duplicates split across train/test, which exact hashing misses because a resize changes every byte. |
| `librsvg2-bin` (apt) | `rsvg-convert`, the SVG renderer — see [Rendering figures](#rendering-figures). Pulls `libcairo2` itself, so cairo is not declared separately. |
| `fonts-dejavu`, `fontconfig` (apt) | The figure typeface, plus the means to verify it actually resolved. |

**Inherited from `py-sci-base`:** git, curl, build-essential, poppler-utils, numpy, pandas, openpyxl
**Inherited from `py-sci-jupyter`:** ipython, ipywidgets, ipykernel
**Inherited from `py-sci-jupyter-ml`:** scikit-learn, scikit-optimize, optuna
**Inherited from `py-sci-jupyter-torch`:** torch, torchvision, torchaudio (CPU wheels; re-pinned to Colab here — see the table above)
**Inherited from `py-sci-jupyter-torch-latex`:** the `devcontainer.metadata` LABEL — `/opt/TinyTeX/bin/current` on `PATH`, LaTeX Workshop extensions/settings

## Rendering figures

**DejaVu Sans is the figure typeface.** `py-manim` renders with DejaVu because
that is the only family in its image, so pinning the same family here keeps an
animation and the hand-authored SVG of the same diagram in one typeface instead
of two. Author figures against `DejaVu Sans`, not a host-only font.

The failure this prevents is quiet: with no system font installed, fontconfig
substitutes silently, the PNG still looks plausible, and every text extent
measured off it is wrong. `fc-match` is the cheap assertion —

```bash
fc-match "DejaVu Sans"          # -> DejaVuSans.ttf: "DejaVu Sans" "Book"
```

**`rsvg-convert` renders SVG.** It is the only SVG renderer here, deliberately —
one tool per format, so there is never a question of which output is the real
one. It shapes text through Pango/HarfBuzz.

Two alternatives were measured against it on a real CSS-styled figure and both
rejected:

- **`cairosvg`** shipped here briefly. Geometry matched `rsvg-convert` pixel for
  pixel, but text drifted — it lays out through cairo's "toy" text API, so glyph
  advances accumulate error and the two renderers disagreed on ~6% of pixels,
  all of it type, worsening along each line. Fine for embedding a figure;
  useless for deciding where text ends.
- **PyMuPDF** cannot render these figures at all. MuPDF's SVG parser does not
  apply `<style>` block CSS selectors, so class-styled elements fall back to
  black fill and the artboard rect swallows the page. It returns a correct page
  rect and a valid PNG that is entirely black — a silent failure, and Illustrator
  exports styling as CSS classes exclusively.

PyMuPDF remains the right tool for *PDF* text extraction and editing, which
poppler's CLI does not cover. It is not a substitute for `rsvg-convert`.

```bash
rsvg-convert -w 1750 figure.svg -o figure.png     # -b white for an opaque PNG
```

**Measuring an SVG's true ink bounds.** `rsvg-convert` renders a transparent
background, so the ink box is just the bbox of the alpha channel — provided the
figure's own opaque artboard rect is stripped first:

```python
import re, subprocess
from PIL import Image

probe = re.sub(r'<rect id="background".*?/>', "", svg_text, flags=re.S)
# ... write probe, render it, then:
bbox = Image.open("probe.png").convert("RGBA").getchannel("A").getbbox()
```

Two traps, both silent:

- **Render padded, well outside the declared `viewBox`.** Text that overflows
  the artboard is clipped by the render, so measuring the artboard as-declared
  reports no overflow no matter how far the text runs past it.
- **Rewrite `width`/`height` whenever you rewrite `viewBox`.** Change only the
  `viewBox` and the old intrinsic size stays in force; the renderer scales the
  result to fit it and every measurement comes back short by that ratio.

Worth the trouble because text overflow is invisible in source: an SVG whose
labels run past the artboard renders without complaint and only looks wrong
once someone opens it. Measure, then set the `viewBox` from the result.

> **Host caveat.** macOS does not ship DejaVu. A figure authored for DejaVu
> will substitute when opened in Illustrator or Preview on a Mac unless the
> family is installed there (it is free — dejavu-fonts.github.io). Rendering
> inside this image is unaffected; only host-side editing and preview are.

## Deliberately NOT included

- **Project-local packages.** Anything installed editable from a consuming
  repo (e.g. a repo's own `nbtools`-style helper package) stays in that repo
  and is installed via `pip install -e` at container start. Baking it here
  would freeze a project's internal tooling into a shared image.
- **Course- or project-specific Jupyter kernelspecs.** This image ships the
  stock `python3` kernel only. A consuming repo that wants a named kernel
  should create the kernelspec in its own `postCreateCommand` — or, for
  headless execution, pass the kernel explicitly (e.g. `--kernel python3`)
  rather than depending on a named kernel existing in the image.

## Build & publish

```bash
docker build -t ghcr.io/mk-imagine/py-dsml:latest .
docker push ghcr.io/mk-imagine/py-dsml:latest
```

CI builds and pushes on any change under `py-dsml/`, and on
`workflow_dispatch` cascade from the parent's `trigger-children` job.

## Use in a devcontainer

```jsonc
{
    "name": "my-curriculum-repo",
    "image": "ghcr.io/mk-imagine/py-dsml:latest",
    // Fills the TeX volume from the pinned latex-distro image, once (a copy of
    // dev-infra's scripts/drop-stale-container.sh; root README, "Read-only
    // from a pinned image").
    "initializeCommand": "sh .devcontainer/drop-stale-container.sh '${localWorkspaceFolder}'",
    "mounts": [
        "type=volume,source=latex-distro-<digest>,target=/opt/TinyTeX,readonly,volume-nocopy,volume-label=fill-from=ghcr.io/mk-imagine/latex-distro@sha256:<digest>:/opt/TinyTeX"
    ],
    "postCreateCommand": "mkdir -p ~/.config/git && { curl -fsSL https://gist.githubusercontent.com/mk-imagine/cf71d040d468af090a7fe65568470a09/raw/ignore -o ~/.config/git/ignore || echo 'warn: global gitignore fetch failed; continuing without it'; } && git config --global core.excludesfile ~/.config/git/ignore",
    "remoteUser": "devuser"
}
```

The `remoteEnv` and `customizations` keys are inherited from the LaTeX
parent — drop the `initializeCommand` and `mounts` if the repo has no LaTeX
output.

### A note on the global-gitignore fetch

The `curl` above is wrapped so a fetch failure **warns instead of aborting
container creation**. In the original `&&`-chained form, an unreachable gist
took the whole `postCreateCommand` down with it and the container came up
misconfigured; git tolerates an `excludesfile` that does not exist, so
continuing is strictly better than failing.

The URL is a **mutable** gist ref (`/raw/ignore` always serves the latest
revision). That is deliberate — it is how the ignore rules propagate to every
consuming repo without touching each one — but it does mean the fetched
content can change without review. A repo that needs reproducibility over
propagation can pin the immutable revision instead:

```
https://gist.githubusercontent.com/mk-imagine/cf71d040d468af090a7fe65568470a09/raw/3841eeada1c2164f6ae33d54f1d6f8c7dd298dff/ignore
```

Pinning is a per-repo call, not a default: it trades away the central-update
property the shared gist exists to provide. The unpinned form remains the
repo-wide convention (see the "New devcontainer checklist"), so changing the
default belongs in that checklist rather than in one image's README.
