# dev-infra

Shared development infrastructure published to GHCR. All images are multi-arch (arm64 + amd64) except `py-torch-cuda`, which is amd64-only, and all are built via GitHub Actions.

## Images

All images live under `ghcr.io/mk-imagine/`:

| Image | Description | Source |
|-------|-------------|--------|
| [`latex-distro`](#latex-distro) | TinyTeX that repositories mount read-only, pinned by digest | `latex-distro/` |
| [`latex-runtime`](#latex-runtime) | Minimal Debian runtime for building LaTeX with `latex-distro`'s TeX mounted | `latex-runtime/` |
| [`latex-cv`](#latex-cv) | `latex-runtime` with `latex-distro`'s TinyTeX baked in, plus EB Garamond — for the CV repo, nothing mounted | `latex-cv/` |
| [`r-stats-base`](#r-stats-base) | R 4.5.2, pandoc 3.9, radian, core R packages | `r-stats-base/` |
| [`r-stats-psy`](#r-stats-psy) | Base + psychology statistics R packages | `r-stats-psy/` |
| [`py-sci-base`](#py-sci-base) | Python 3.13, numpy, pandas, openpyxl, system essentials | `py-sci-base/` |
| [`py-sci-jupyter`](#py-sci-jupyter) | Base + ipython, ipywidgets, ipykernel | `py-sci-jupyter/` |
| [`py-manim`](#py-manim) | Jupyter + manim, cairo/pango/ffmpeg; LaTeX from the mounted `latex-distro` | `py-manim/` |
| [`py-sci-jupyter-ml`](#py-sci-jupyter-ml) | Jupyter + scikit-learn, scikit-optimize, optuna | `py-sci-jupyter-ml/` |
| [`py-sci-jupyter-torch`](#py-sci-jupyter-torch) | ML + torch, torchvision, torchaudio | `py-sci-jupyter-torch/` |
| [`py-sci-jupyter-torch-latex`](#py-sci-jupyter-torch-latex) | Torch + LaTeX devcontainer metadata (no packages) | `py-sci-jupyter-torch-latex/` |
| [`py-dsml`](#py-dsml) | Torch-LaTeX + nbclient/nbformat, matplotlib/seaborn, dill, pytest, SVG rendering | `py-dsml/` |
| [`py-sci-psy`](#py-sci-psy) | Base + plotly, kaleido, chromium; LaTeX devcontainer metadata; no Jupyter | `py-sci-psy/` |
| [`py-torch-cuda`](#py-torch-cuda) | GPU PyTorch — CUDA wheels, no Jupyter, amd64-only | `py-torch-cuda/` |
| [`plantuml`](#plantuml) | PlantUML CLI — JRE + Graphviz + pinned `plantuml.jar` | `plantuml/` |
| [`playwright-cli`](#playwright-cli) | Playwright CLI + Chromium — one headless browser container per Claude Code session | `playwright-cli/` |
| [`playwright-egress`](#playwright-egress) | Squid egress proxy for a `playwright-cli` browser — refuses the host and every local network | `playwright-egress/` |
| [`playwright-kpxc`](#playwright-kpxc) | KeePassXC browser-protocol client — fetches one login for a host helper to fill into a `playwright-cli` browser | `playwright-kpxc/` |

> **Runtime user.** Every image except `latex-distro`, `playwright-egress` and `playwright-kpxc` starts as root and steps down to `devuser` (UID 1000) in `dev-entrypoint`, except under rootless Docker, where container root is the unprivileged host user who owns the mounted files, so it stays. `--user 0` no longer gives root (use `-e DEV_ENTRYPOINT_STAY=1`), and `docker exec` runs as root unless given `-u devuser`. Details in CLAUDE.md, *User inside containers*.

### Image dependencies

Each image's full dependency list, including packages inherited from parent images. Inherited dependencies are marked with the source image.

#### `latex-distro`

> Standalone image (Debian 12 slim) that carries TinyTeX at `/opt/TinyTeX`, for a repository to mount read-only, pinned by digest, from a volume filled once from it ([Read-only from a pinned image](#read-only-from-a-pinned-image)). Nothing runs it.

**System packages:** wget, perl, ca-certificates, xz-utils, gnupg, libfontconfig1, fontconfig

**LaTeX packages (via tlmgr):**

| Category | Packages |
|----------|----------|
| TeX/LaTeX Core | tex, latex, latex-bin, plain, etex, kpathsea, tex-ini-files, latexconfig, texlive.infra, texlive-scripts, texlive-scripts-extra, metafont, mfware, knuth-lib, latexmk, tools |
| LaTeX3 | l3kernel, l3packages |
| PDF/Output Drivers | pdftex, dvipdfmx, dvips, epstopdf, epstopdf-pkg, grfext, extractbb |
| Fonts | cm, ec, lm, lm-math, cm-super, amsfonts, psnfss, doublestroke, inconsolata, helvetic, times, symbol, zapfding, fontspec, latex-fonts, glyphlist, modes |
| Math | amsmath, amscls, cancel, unicode-math, lualatex-math |
| Graphics | graphics, graphics-cfg, graphics-def, xcolor |
| Typesetting/Layout | geometry, booktabs, float, listings, fancyvrb, framed, setspace, mdwtools, enumitem, textpos, titlesec, fancyhdr, parskip, ragged2e, pdflscape, tcolorbox, environ, trimspaces, tikzfill |
| Bibliography | bibtex, natbib, biblatex, biber |
| PDF/Hyperlinks | hyperref, nameref, bookmark, hycolor, pdfescape, gettitlestring, rerunfilecheck |
| Programming Utilities | etoolbox, etexcmds, ltxcmds, letltxmacro, iftex, infwarerr, filehook, kvoptions, kvsetkeys, kvdefinekeys, xkeyval, intcalc, bigintcalc, refcount, uniquecounter, stringenc, atbegshi, atveryend, auxhook, firstaid, ctablestack, bitset, pdftexcmds |
| Unicode/Language | babel, hyph-utf8, hyphen-base, dehyph, unicode-data, euenc, xunicode, tipa, selnolig |
| LuaTeX | luatex, luahbtex, luaotfload, lualibs, luatexbase, lua-uni-algos, lua-alt-getopt |
| XeTeX | xetex, xetexconfig |
| Presentations | beamer, pgf, translator, moloch, pgfopts |
| Manim (`py-manim`) | standalone, preview, dvisvgm, babel-english |
| APA style (7th edition) | apa7, biblatex-apa, csquotes, apacite, endfloat, threeparttable, scalerel, substr, txfonts, sttools, draftwatermark, caption |
| MDPI journal class (`mdpi.cls`, which ships with MDPI's template) | lastpage, lineno, tabto-ltx, colortbl, soul, multirow, microtype, changepage, frankenstein, was, pbox, tocloft, marginnote, marginfix, enotez, translations, xstring, subfig, alphalph, ulem, wasysym, wasy, wasy-type1, mathcomp, bbm-macros, verse, cleveref, koma-script, newfloat, seqsplit, palatino, mathpazo |
| Misc | url, lipsum |

---

#### `latex-runtime`

> Standalone runtime image (Debian 12 slim). Minimal companion to `latex-distro`: the smallest base that **builds** LaTeX with `latex-distro`'s TeX mounted read-only at `/opt/TinyTeX` — `PATH` already points at `/opt/TinyTeX/bin/current`. Includes a `devuser` (UID 1000).

**System packages (apt):** perl, libfontconfig1, fontconfig, gnupg, wget, curl, ca-certificates, git, python3, poppler-utils, ghostscript

| Package | Why it's needed |
|---------|-----------------|
| perl | `latexmk` is a Perl script |
| libfontconfig1 | XeLaTeX/LuaLaTeX fail to start without it (fontspec / OpenType) |
| fontconfig | font lookup for XeLaTeX and LuaLaTeX (`fc-cache`) |
| gnupg | `tlmgr` verified downloads (`latex-cv` installs its own packages) |
| wget, ca-certificates | `tlmgr` package downloads over HTTPS |
| curl | the global gitignore download in a consuming dev container's `postCreateCommand` ([Global gitignore](#global-gitignore)); without it the command exits 127 and the rest are skipped |
| git | devcontainer / source hygiene |
| python3 | utility scripts (e.g. aux-file cleanup) |
| poppler-utils | reading the built PDF back: `pdftoppm`/`pdftocairo` render pages to PNG, `pdfinfo` reports page count and size, `pdftotext` makes the text greppable. LaTeX exits 0 on plenty of visually broken output, and TinyTeX ships nothing that can inspect a PDF. |
| ghostscript | EPS figures: pdfLaTeX converts an `.eps` file with `repstopdf` from the mounted TeX, which calls `gs`, and TinyTeX does not ship it. Some publisher classes put an EPS logo on every title page (MDPI's `mdpi.cls` does), so without it no document in that class builds. |

> **No baked TeX.** TinyTeX comes from the mounted `latex-distro` — do not `apt install texlive` here. The mount is read-only, so a package the documents need goes in its list (`latex-distro/latex_packages.txt`) and reaches each repository as a new pin.

---

#### `latex-cv`

> Parents: `latex-runtime` (the runtime) and `latex-distro` (the TeX, copied from its `/opt/TinyTeX`). The one LaTeX image with TeX baked in, for a separate, private repository's CV and resume, whose CI typesets in the same image: the resume's two-page limit needs identical TeX on that machine and in CI. The consumer pins this image by digest, so an update reaches it only as a pin change its CI can check. **Mount nothing at `/opt/TinyTeX` on it**: a mount there hides the baked TeX.

**LaTeX packages (via tlmgr), added to `latex-distro`'s:** ebgaramond

**Inherited from `latex-distro`:** TinyTeX and every package in its list (above), as of the `latex-distro` build it copied. Only `tlmgr` itself is updated here; package updates come from `latex-distro` (see *Updating LaTeX*).

**Inherited from `latex-runtime`:** perl, libfontconfig1, fontconfig, gnupg, wget, curl, ca-certificates, git, python3, poppler-utils, ghostscript; `devuser` and `dev-entrypoint`

---

#### `r-stats-base`

> Base image: `rocker/r-ver:4.5.2` (R 4.5.2). Includes Pandoc 3.9, radian console, and core R packages.

**System packages (apt):** git, tmux, wget, perl, curl, jq, htop, tree, python3-pip, libxml2-dev, libuv1-dev, libssl-dev, libcurl4-openssl-dev, zlib1g-dev, libfontconfig1-dev, libharfbuzz-dev, libfribidi-dev, libfreetype6-dev, libpng-dev, libtiff5-dev, libjpeg-dev, libxt6t64, cmake

**Tools:** Pandoc 3.9, radian (Python-based R console), APA CSL style

**R packages:**

| Category | Packages |
|----------|----------|
| Data wrangling | dplyr, tidyverse, readxl, reshape2 |
| Visualization | ggplot2, latex2exp |
| Reporting | rmarkdown, knitr, formatR |
| Statistics | rcompanion, languageR |
| Machine learning | caret |
| IDE support | languageserver with its default backends lintr (diagnostics) and styler (formatting, also knitr's `tidy = "styler"`), httpgd; processx, later, jsonlite (for the VS Code R extension's `sess` package, which the extension installs itself) |

---

#### `r-stats-psy`

> Parent: `r-stats-base`. Adds psychology and statistics R packages.
>
> **TeX:** consuming devcontainers mount `latex-distro`'s TeX read-only at `/opt/TinyTeX` for PDF rendering ([Interface contract](#interface-contract-for-consuming-devcontainers)).

**Inherited from `r-stats-base`:** all system packages, tools (Pandoc, radian), and R packages listed above.

**Additional R packages:**

| Category | Packages |
|----------|----------|
| Core psychology statistics | psych, emmeans, car, effectsize |
| Specialized analyses | heplots, ppcor, lm.beta, agricolae, mvoutlier, interactions, candisc, corpcor, Hmisc, SHT, factoextra |
| Regression and mixed models | lmerTest, influence.ME, HLMdiag, multilevel, effects, rockchalk, scatterplot3d, glmnet, VGAM, pls |
| Mediation, structural equation and latent class models | mediation, MBESS (with OpenMx), lavaan, semPlot, lavaanPlot, glca |
| From the CRAN archive (pinned) | Routliers 0.0.0.3 (archived on CRAN 2026-05-08), DiscriMiner 0.1-29 (archived on CRAN 2022-06-22); see the Dockerfile |

---

#### `py-sci-base`

> Base image: `python:3.13-slim`. Core scientific Python stack.

**System packages (apt):** git, curl, build-essential, poppler-utils

**Python packages:** numpy, pandas, openpyxl

---

#### `py-sci-jupyter`

> Parent: `py-sci-base`. Adds Jupyter notebook infrastructure.

**Inherited from `py-sci-base`:** all system packages and Python packages (numpy, pandas, openpyxl).

**Additional Python packages:** ipython, ipywidgets, ipykernel

---

#### `py-manim`

> Parent: `py-sci-jupyter`. Manim animation rendering. Sits directly on the Jupyter layer rather than deeper in the chain so the `%%manim` cell magic can render a scene and embed the video inline, without pulling in the multi-GB torch stack it would never import.

**Inherited from `py-sci-base`:** git, curl, build-essential, poppler-utils, numpy, pandas, openpyxl

**Inherited from `py-sci-jupyter`:** ipython, ipywidgets, ipykernel

**Additional system packages:** ffmpeg, libcairo2-dev, libpango1.0-dev, pkg-config

**Additional Python packages:** manim (pulls scipy, pycairo, manimpango, moderngl, networkx, pillow, rich, svgelements, skia-pathops, av), pyyaml (scenes read a project's YAML style declaration)

**Image metadata:** `/opt/TinyTeX/bin/current` prepended to `PATH`; Python and Jupyter extensions. The LaTeX Workshop extensions carried by `py-sci-jupyter-torch-latex` are omitted — manim invokes `latex` internally, so it needs the binaries but not a `.tex` editing IDE.

**Requires `latex-distro`'s TeX mounted at `/opt/TinyTeX`** for `Tex`/`MathTex`. The pipeline is `latex` → `.dvi` → `dvisvgm` → SVG, which depends on `standalone`, `dvisvgm` and `babel-english` in `latex-distro`. Scenes using only geometry render without it.

---

#### `py-sci-jupyter-ml`

> Parent: `py-sci-jupyter`. Adds machine learning libraries.

**Inherited from `py-sci-base`:** git, curl, build-essential, poppler-utils, numpy, pandas, openpyxl

**Inherited from `py-sci-jupyter`:** ipython, ipywidgets, ipykernel

**Additional Python packages:** scikit-learn, scikit-optimize, optuna

---

#### `py-sci-jupyter-torch`

> Parent: `py-sci-jupyter-ml`. Adds PyTorch stack (CPU wheels).

**Inherited from `py-sci-base`:** git, curl, build-essential, poppler-utils, numpy, pandas, openpyxl

**Inherited from `py-sci-jupyter`:** ipython, ipywidgets, ipykernel

**Inherited from `py-sci-jupyter-ml`:** scikit-learn, scikit-optimize, optuna

**Additional Python packages:** torch, torchvision, torchaudio

---

#### `py-sci-jupyter-torch-latex`

> Parent: `py-sci-jupyter-torch`. Adds no packages — bakes LaTeX devcontainer configuration into a `devcontainer.metadata` LABEL, inherited by any consuming `devcontainer.json`. Pairs with `latex-distro`'s TeX, which the consuming repository mounts at `/opt/TinyTeX`.

**Inherited:** the full `py-sci-*` chain (see `py-sci-jupyter-torch`)

**Additional Python packages:** none

**Image metadata:** `/opt/TinyTeX/bin/current` prepended to `PATH`; LaTeX Workshop extensions and settings. The repository mounts the TeX itself.

---

#### `py-dsml`

> Parent: `py-sci-jupyter-torch-latex`. Completes the notebook-authoring and headless-execution stack — generate, execute, and verify notebooks without installing anything at container start.

**Inherited from `py-sci-base`:** git, curl, build-essential, poppler-utils, numpy, pandas, openpyxl

**Inherited from `py-sci-jupyter`:** ipython, ipywidgets, ipykernel

**Inherited from `py-sci-jupyter-ml`:** scikit-learn, scikit-optimize, optuna

**Inherited from `py-sci-jupyter-torch`:** torch, torchvision, torchaudio (re-pinned here to Colab's CPU-runtime `+cpu` builds)

**Inherited from `py-sci-jupyter-torch-latex`:** the LaTeX `devcontainer.metadata` LABEL

**Additional system packages:** fonts-dejavu, fontconfig, librsvg2-bin

**Additional Python packages:** scipy, statsmodels, joblib, threadpoolctl, nbclient, nbformat, matplotlib, seaborn, dill, pytest, pillow, gdown, imagehash, tensorboard, tensorboard-data-server

**Colab parity:** every Python package that Colab's default runtime also has is installed at Colab's exact version, generated from Google's published `pip freeze` (`py-dsml/colab-constraints.txt`, regenerated by `py-dsml/colab-pins.py`; a weekly check flags when Colab moves on). See [`py-dsml/README.md`](py-dsml/README.md#pinned-to-google-colab).

**Tags:** `:latest`, `:colab` (an alias of `:latest`, always the same image; it names the Colab version pinning) and `:<commit-sha>`.

**Image metadata:** `/home/devuser/.local/bin` prepended to `PATH` via `ENV`, so console scripts from a `pip install` run inside a live container (which falls back to the user scheme under the non-root default user) are found. It composes with rather than replaces the inherited LaTeX `remoteEnv`, which interpolates `${containerEnv:PATH}`.

**Rendering:** SVG figures are rasterized with `rsvg-convert` (the only SVG renderer in the image, deliberately) against DejaVu Sans. See [`py-dsml/README.md`](py-dsml/README.md) for why `cairosvg` and PyMuPDF were measured and rejected, and for the ink-bounds measurement recipe.

**Not included by design:** project-local editable packages, and course/project-specific Jupyter kernelspecs — this image ships the stock `python3` kernel only. See `py-dsml/README.md`.

---

#### `py-sci-psy`

> Parent: `py-sci-base`. Psychology-research image — numpy/pandas modelling plus plotly figures destined for LaTeX. Script-driven, so no Jupyter layer. Carries a copy of the LaTeX `devcontainer.metadata` LABEL (`/opt/TinyTeX/bin/current` on `PATH`; the repository mounts the TeX).

**System packages (apt):** chromium, fonts-dejavu, fontconfig

| Package | Why it's needed |
|---------|-----------------|
| chromium | kaleido v1 renders through a real browser; `write_image()` fails without one. Debian's build is used because `plotly_get_chrome` fetches Chrome for Testing, which is `linux64`-only and cannot serve the arm64 half of a multi-arch image. |
| fonts-dejavu | chromium ships no fonts — labels export as tofu boxes without one. Same family as `py-manim` and `py-dsml`. |
| fontconfig | Font discovery (`fc-match`/`fc-list`); how a build script asserts the intended family resolved. |

**Python packages:** plotly, kaleido

**Inherited from `py-sci-base`:** numpy, pandas, openpyxl · git, curl, build-essential, poppler-utils

Deliberately absent: Jupyter, matplotlib/seaborn (this image standardises on plotly; `py-dsml` covers matplotlib work), torch, and any CUDA.

---

#### `py-torch-cuda`

> Standalone GPU image (`python:3.13-slim`). No parent, and deliberately not part
> of the `py-sci-*` chain: no Jupyter layer, no pandas/openpyxl science stack.
> **amd64-only** — PyTorch publishes CUDA wheels for x86_64 alone.

**System packages (apt):** git, curl

> Torch needs *no* apt packages: the CUDA wheels are self-contained. These two
> are a usability choice for a prototyping box, confirmed by installing torch
> into a stock `python:3.13-slim` container with nothing added.

**Python packages:** torch, torchvision, numpy — from `--index-url https://download.pytorch.org/whl/cu132`

**Size: 8.07GB.** Most of it is the vendored CUDA 13.2 runtime pulled in as pip
dependencies (`nvidia-cudnn-cu13` alone is ~2GB), plus `triton`. This is why the
workflow skips the GHA layer cache. Runner disk is not a constraint — a build
measured 105GB free — so no cleanup step is needed.

**No `nvidia/cuda` base image.** The PyTorch CUDA wheels vendor their own CUDA
runtime and cuDNN as ordinary pip dependencies (the `nvidia-*` packages), so the
only host requirements are the NVIDIA driver and `nvidia-container-toolkit`. A
CUDA base image would roughly double the size to supply a toolkit that matters
only when compiling CUDA extensions from source. If that need appears, add a
`-devel` variant rather than inflating this one.

**No `torchaudio`.** It entered maintenance mode in 2.8, had its APIs removed in
2.9, and 2.11 was its final release — it is not published for torch 2.12+ and no
`cu132` wheel exists at any Python version. Audio/video decoding moved to
`torchcodec`; install it per-experiment. Keeping `torchaudio` would mean pinning
torch back two minor versions for an end-of-life package.

> **Check Ampere support when bumping the CUDA index.** CUDA 13 dropped every
> architecture below Turing. After changing the `cu1xx` index, verify the target
> card is still compiled in rather than assuming:
> ```bash
> docker run --rm --gpus all ghcr.io/mk-imagine/py-torch-cuda:latest \
>   python -c "import torch; print(torch.cuda.get_arch_list())"
> ```
> `sm_86` must appear for an RTX 3070, or Ampere silently falls back to PTX JIT.

**Host requirements:** NVIDIA driver and `nvidia-container-toolkit`. Run with `--gpus all`:

```bash
docker run --rm --gpus all ghcr.io/mk-imagine/py-torch-cuda:latest \
  python -c "import torch; print(torch.cuda.is_available(), torch.cuda.get_device_name(0))"
```

---

#### `plantuml`

> Standalone CLI image (Debian 12 slim) for rendering PlantUML diagrams. No parent.

**System packages (apt):** default-jre-headless, graphviz, fonts-dejavu, ca-certificates, curl

**Tools:** `plantuml` wrapper on `PATH` invoking the pinned `plantuml.jar` under `/opt/plantuml/`. Version pinned via `ARG PLANTUML_VERSION` in the Dockerfile — bump to pull a newer release from [plantuml/plantuml releases](https://github.com/plantuml/plantuml/releases).

**Usage:**

```bash
# Render a .puml file from the current directory
docker run --rm -v "$PWD":/work ghcr.io/mk-imagine/plantuml:latest plantuml diagram.puml

# Interactive shell
docker run --rm -it -v "$PWD":/work ghcr.io/mk-imagine/plantuml:latest bash
```

---

#### `playwright-cli`

> Standalone image (Node 24, Debian 12 slim) running Microsoft's [Playwright CLI](https://github.com/microsoft/playwright-cli) with a headless Chromium. No parent. Built for one container per Claude Code session: Claude stays on the host and reaches the container through a `playwright-cli` shim on the host `PATH`, kept in a separate repository.

**npm (global):** `@playwright/cli` — version pinned via `ARG PLAYWRIGHT_CLI_VERSION`; the weekly **Check Playwright CLI version** workflow fails while a newer release exists, because each release pins its own Chromium

**Browser:** Chromium (Chrome for Testing build) under `/ms-playwright`, with its system libraries from `playwright-cli install-browser --with-deps`; no headless shell, which the CLI does not use

**Helpers:**
- `pw-exec` — what the shim runs through `docker exec`; records each call for the watchdog and refuses `close-all`/`kill-all`, which would close other agents' browsers in the same container
- `pw-exec fill-secret <target>` (`pw-fill-secret`) — fills the text on stdin into a field, so a password never appears on a command line (`ps`, `docker top`), and redacts it from the CLI's output; used by a host login helper with [`playwright-kpxc`](#playwright-kpxc)
- `pw-passkey.js` — loaded into every page before the page's own scripts (`PLAYWRIGHT_MCP_INIT_SCRIPT`). Unhandled, a passkey request never settles in this headless Chromium and the page stops taking input; this holds the top page's request instead, rejecting it after the page's timeout, for a host helper to answer with a passkey from KeePassXC. Autofill (conditional) requests and requests from frames go to the browser as before. It also tells the top page there is a user-verifying platform authenticator (`isUserVerifyingPlatformAuthenticatorAvailable()`, `getClientCapabilities()`), which KeePassXC acts as, so sites that offer passkeys only on such a device (Duo) offer one; and it refuses a request to create a passkey at once with `NotAllowedError`, since that too would never settle and nothing here creates passkeys
- `pw-exec passkey-answer` (`pw-passkey-answer`) — hands the passkey answer on stdin (from `kpxc-client passkey`) to the page's held request, keeping it off command lines and out of the CLI's output; exits 0 only if the page took it
- `pw-idle-watchdog` — the container's main process; exits after `PW_IDLE_TIMEOUT` seconds (default 7200) with no call, which removes a container started with `--rm`
- `/opt/playwright-cli/skill/` — the CLI's own agent skill, for the host's sync script to copy out of this exact image

**Environment:** `NO_UPDATE_NOTIFIER=1` (no `npm install -g` advice to the agent), `PLAYWRIGHT_MCP_BROWSER=chromium`, `PLAYWRIGHT_MCP_FILE_PATHS=absolute` (paths the host can open, because the shim mounts the output directory at the same path), `PLAYWRIGHT_MCP_INIT_SCRIPT=/opt/playwright-cli/pw-passkey.js`

**Usage:** through the shim, which starts one container per session and project with flags like these (CI's second smoke step uses the same set):

```bash
docker run -d --rm --init --name pw-<session>-<hash> \
  --cap-drop=ALL --cap-add=SETUID --cap-add=SETGID --security-opt no-new-privileges --read-only \
  --tmpfs /tmp:rw,nosuid,nodev,size=1g \
  --tmpfs /home/devuser:rw,nosuid,nodev,mode=1777,size=512m \
  --memory 4g --pids-limit 2048 \
  --network pw-<session>-<hash> \
  -e PLAYWRIGHT_MCP_PROXY_SERVER=http://pw-<session>-<hash>-proxy:3128 \
  -v "$OUT:$OUT" -e PLAYWRIGHT_MCP_OUTPUT_DIR="$OUT" \
  ghcr.io/mk-imagine/playwright-cli@<digest>
docker exec -w "$OUT" pw-<session>-<hash> pw-exec open https://example.com
```

Chromium runs with `--no-sandbox` (Playwright's default), so the container is the only sandbox around pages the agent visits. Its network `pw-<session>-<hash>` is created with `--internal` and has no route out: the browser reaches the web only through its [`playwright-egress`](#playwright-egress) proxy.

#### `playwright-egress`

> Standalone image (Debian 12 slim) running Squid as the only way out for one `playwright-cli` browser. No parent. Chromium's local-network protection blocks a page's own requests to services on the host but not navigations the page starts, so without this a visited page could send requests to anything listening on the host.

**apt:** `squid`, plus `apt-get upgrade` of the base image's packages. Rebuilt from scratch every Monday, so Debian security fixes arrive without a commit

**Helpers:**
- `pw-egress` — the main process: writes `/tmp/squid.conf` from `/etc/pw-egress/squid.conf.in`, runs Squid in the foreground as `devuser`, and exits once its browser container stops resolving
- `pw-egress set-ports "5173 3000"` — replaces the host ports the browser may reach, from the next request on, with no reload (`""` closes them all); `pw-egress ports` prints them. Squid reads the list through `pw-egress optin-helper`, an external ACL helper

**Refuses** every destination whose *resolved* address is local: `0.0.0.0/8` (OrbStack's `host.docker.internal` is `0.250.250.254`), private and CGNAT ranges (Docker Desktop's host is `192.168.65.254`), loopback, link-local (cloud metadata), benchmarking, multicast/reserved, and their IPv6 equivalents. A public name that resolves to a local address is refused too.

**Environment:**
- `PW_HOST_PORTS` — the host ports the browser may reach at start, e.g. a dev server (`"5173 3000"`); default none. Open only to requests that name `PW_HOST_NAME`, never its raw address
- `PW_HOST_NAME` — the host's name for that opt-in (default `host.docker.internal`)
- `PW_BROWSER_HOST` — the browser container's name; the proxy exits once it stops resolving, or if it never resolves within `PW_BROWSER_GRACE` seconds (default 120)

**Usage:** the shim starts one per browser, on the browser's internal network and a shared egress network:

```bash
docker run -d --rm --init --name pw-<session>-<hash>-proxy \
  --cap-drop=ALL --security-opt no-new-privileges --read-only \
  --tmpfs /tmp:rw,nosuid,nodev,size=64m --memory 256m --pids-limit 256 \
  --network pw-<session>-<hash> --network pw-egress \
  -e PW_BROWSER_HOST=pw-<session>-<hash> [-e PW_HOST_PORTS="5173"] \
  ghcr.io/mk-imagine/playwright-egress@<digest>
docker exec pw-<session>-<hash>-proxy pw-egress set-ports "5173 3000"   # later, to change them
```

#### `playwright-kpxc`

> Standalone image (Python 3.13 slim) holding a client for KeePassXC's browser-integration protocol. No parent. Built for a host-side login helper, kept in a separate repository, that fills a password into a `playwright-cli` browser without the agent seeing it: the helper runs this client with no network, connects its stdin and stdout to `keepassxc-proxy` (the relay KeePassXC ships for browser extensions), and hands the login it gets back to `pw-exec fill-secret`, or a passkey answer to `pw-exec passkey-answer`.

**pip:** `pynacl` — NaCl `crypto_box`, which KeePassXC's protocol encrypts every message with

**apt:** `apt-get upgrade` of the base image's packages. Rebuilt from scratch every Monday, so Python-image and Debian security fixes arrive without a commit

**Helper:** `kpxc-client`
- `connect` — asks KeePassXC to approve the client; the user names the connection in KeePassXC, which stores it in the selected database
- `status` — no dialogs: whether the selected database is unlocked and accepts the stored connection
- `login URL [--as USERNAME]` — fetches the login for URL (KeePassXC asks the user to allow it), then locks the selected database
- `passkey ORIGIN REQUEST` — asks KeePassXC to answer a page's passkey request (KeePassXC checks the request's domain against ORIGIN, asks the user to approve, and signs the challenge itself; the private key never leaves it), then locks the selected database

Every frame `kpxc-client` writes to stdout goes on to KeePassXC, except frames with a top-level `relay` key: those carry results for the helper, which must never forward them, and they are the only place a password or passkey answer appears. Status lines on stderr never contain one. KeePassXC checks a connection against the database selected in its window, so a connection made in a database of its own reaches no other database.

**Usage:** the helper runs one client per request, with stdin and stdout connected to `keepassxc-proxy`, under these flags (CI's second smoke step uses the same set):

```bash
docker run -i --rm --init --network none \
  --cap-drop=ALL --security-opt no-new-privileges --read-only \
  --tmpfs /tmp:rw,nosuid,nodev,size=16m --memory 128m --pids-limit 64 \
  -v "$CONNECTION:/run/kpxc/connection.json:ro" \
  ghcr.io/mk-imagine/playwright-kpxc@<digest> kpxc-client login https://example.com/
```

---

### Pulling images

All images are public. No authentication required:

```bash
docker pull ghcr.io/mk-imagine/r-stats-psy:latest
```

### Tags

Each image is tagged with `latest` and the short commit SHA for rollback. `py-dsml` is also tagged `colab`, an alias of `latest` that CI verifies is the same manifest.

A package's version list on GitHub also shows **untagged** versions after every
build. Those are the per-architecture manifests that the multi-arch tags point
at, not leftovers — deleting them breaks `latest`.

## CI/CD

GitHub Actions workflows in `.github/workflows/`, one per image, build
`linux/amd64` and `linux/arm64` natively — one runner per architecture
(`ubuntu-latest` and `ubuntu-24.04-arm`), no QEMU — run each image's `smoke-test.sh` inside the freshly built image, and only
then merge the two into one multi-arch manifest and check both architectures are
present before tagging.
The exception is `build-py-torch-cuda.yml`: amd64-only, a single job, and no GHA
layer cache (a multi-GB image would evict the whole repo's 10GB cache budget).
Each triggers on a push to `main` touching its own directory or workflow file —
and on pull requests, which build and smoke-test without publishing — and a parent's
`trigger-children` job dispatches its children once the parent's new tag is
published:

| Workflow | Path trigger | Cascades to |
|----------|--------------|-------------|
| `build-latex-distro.yml` | `latex-distro/` | `build-latex-cv.yml` |
| `build-latex-runtime.yml` | `latex-runtime/` | `build-latex-cv.yml` |
| `build-latex-cv.yml` | `latex-cv/` | — |
| `build-plantuml.yml` | `plantuml/` | — (standalone) |
| `build-playwright-cli.yml` | `playwright-cli/` | — (standalone) |
| `build-playwright-egress.yml` | `playwright-egress/` | — (standalone) |
| `build-playwright-kpxc.yml` | `playwright-kpxc/` | — (standalone) |
| `build-r-stats-base.yml` | `r-stats-base/` | `build-r-stats-psy.yml` |
| `build-r-stats-psy.yml` | `r-stats-psy/` | — |
| `build-py-sci-base.yml` | `py-sci-base/` | `build-py-sci-jupyter.yml`, `build-py-sci-psy.yml` |
| `build-py-sci-jupyter.yml` | `py-sci-jupyter/` | `build-py-sci-jupyter-ml.yml`, `build-py-manim.yml` |
| `build-py-manim.yml` | `py-manim/` | — |
| `build-py-sci-jupyter-ml.yml` | `py-sci-jupyter-ml/` | `build-py-sci-jupyter-torch.yml` |
| `build-py-sci-jupyter-torch.yml` | `py-sci-jupyter-torch/` | `build-py-sci-jupyter-torch-latex.yml` |
| `build-py-sci-jupyter-torch-latex.yml` | `py-sci-jupyter-torch-latex/` | `build-py-dsml.yml` |
| `build-py-dsml.yml` | `py-dsml/` | — |
| `build-py-sci-psy.yml` | `py-sci-psy/` | — |
| `build-py-torch-cuda.yml` | `py-torch-cuda/` | — (standalone) |

All workflows also support `workflow_dispatch` for manual rebuilds
(`gh workflow run <name>.yml`, or the Actions UI "Run workflow" button).
A dispatched run of `build-latex-distro.yml`, `build-latex-runtime.yml` or
`build-latex-cv.yml` builds without the layer cache, so it installs today's
TeX Live and Debian packages; `scripts/update-latex.sh` relies on that (see
*Updating LaTeX*).

`build-playwright-cli.yml`, `build-playwright-egress.yml` and
`build-playwright-kpxc.yml` run their smoke tests twice: once like every other
image, and once under the hardening flags the host shim (or, for
`playwright-kpxc`, the host login helper) starts their containers with.

`build-playwright-egress.yml` and `build-playwright-kpxc.yml` also run every
Monday. Their scheduled and manual runs build without the layer cache, so the
images pick up that week's security fixes. The host keeps running the digests it
has pinned until its sync script pins the new ones.

Four more workflows check the repository instead of building an image.
**Checks** (`checks.yml`) runs on every pull request and every push to `main`,
with no path filter, so it can be a required status check: `actionlint`,
`shellcheck`, and `.github/scripts/check-repo.py`, which catches what no build
reports — two images sharing a cache scope, a child missing from its parent's
`trigger-children`, a missing smoke test, the copied LaTeX label drifting, a
`#` in an `apt-packages.txt`, `dev-entrypoint` copies that differ, an image
that ends as a user other than root, or a BuildKit setup that skips the Docker
Hub mirror. CLAUDE.md has the full list and the
commands to run the same checks locally.
**Check TeX Live package names** (`check-tex-packages.yml`) confirms every entry
in `latex-distro/` and `latex-cv/latex_packages.txt` still exists upstream, when a list changes and weekly.
**Check Playwright CLI version** (`check-playwright-cli-version.yml`) fails while
npm has a newer `@playwright/cli` than `playwright-cli/Dockerfile` pins, when the
Dockerfile changes and weekly.
**Check Colab pins** (`check-colab-pins.yml`) fails once Google Colab's default
runtime no longer matches `py-dsml/colab-constraints.txt`, and lists what moved,
when the pins or their generator change and weekly.

**Copy images** (`copy-images.yml`) copies the Docker Hub images CI runs as
tools (shellcheck, actionlint, Terraform, Python) to `ghcr.io/mk-imagine`,
unchanged, because GitHub's runners keep hitting Docker Hub's anonymous pull
limit. `.github/copied-images.txt` lists them; CLAUDE.md, *Copied images*, has
how to add or change one. For the same reason every build starts BuildKit from
`mirror.gcr.io`, Google's cache of Docker Hub, and pulls Docker Hub base images
through it, falling back to Docker Hub when the cache does not answer
(CLAUDE.md, *Docker Hub mirror*).

## LaTeX distribution

LaTeX installations (TinyTeX/TeX Live) are 500MB+. Instead of duplicating them
in every image, `latex-distro` carries one TinyTeX tree, and each repository
mounts it read-only, pinned by digest, from a volume filled once from the image.

```
             latex-distro@sha256:<digest>, its /opt/TinyTeX
       copied once into latex-distro-<digest>, a named volume,
                  mounted read-only at /opt/TinyTeX
                ┌──────────┬──────────┬──────────┐
           ┌────▼───┐ ┌────▼───┐ ┌───▼────┐ ┌───▼──────┐
           │ course │ │ course │ │  Manim │ │ Jupyter  │
           │   R    │ │   R    │ │ Python │ │  Python  │
           └────────┘ └────────┘ └────────┘ └──────────┘
```

This replaced the `latex-shared` named volume the old `latex-sidecar` image
used to fill (retired December 2026): each machine filled it once and never
refreshed it, so machines drifted apart and new packages never arrived.

Until December 2026, `latex-distro` was named `latex-sidecar`, and
`latex-runtime` was `latex-base`. Both old packages stay in the registry,
unchanged, for repositories that pin them by digest, but get no new builds. A
repository moves to the new names with its next pin change, which also changes
the path in its `fill-from` label from `/opt/staging/TinyTeX` to `/opt/TinyTeX`.

### Read-only from a pinned image

A repository pins `latex-distro` by digest and mounts its TeX read-only from a
named volume filled once from that image: nothing drifts from what CI runs, and
nothing can be installed into it.

```jsonc
"initializeCommand": "sh .devcontainer/drop-stale-container.sh '${localWorkspaceFolder}'",
"mounts": [
  "type=volume,source=latex-distro-<digest>,target=/opt/TinyTeX,readonly,volume-nocopy,volume-label=fill-from=ghcr.io/mk-imagine/latex-distro@sha256:<digest>:/opt/TinyTeX"
],
"remoteEnv": { "PATH": "/opt/TinyTeX/bin/current:${containerEnv:PATH}" }
```

- **Why a volume, not the image itself.** A `type=image` mount would need no
  volume, but Docker loses one when its engine restarts (an OrbStack upgrade or
  restart, a reboot). A container made before the restart then fails to start
  ("cannot access path .../merged/opt/TinyTeX: no such file or directory") or,
  without `image-subpath`, starts with the mount silently empty, and only a new
  container recovers ([moby/moby#50999](https://github.com/moby/moby/issues/50999)).
  A named volume is attached anew at every start. This is a stopgap; see
  [Undoing the volume](#undoing-the-volume).
- **`scripts/drop-stale-container.sh` fills the volume.** Each consuming
  repository copies it byte for byte into `.devcontainer/` and runs it as
  `initializeCommand`, on the host:
  - it pulls the image, and copies the `fill-from` label's `<image>:<path>` into
    the volume once, under a lock with a marker written last, so two opens at
    once fill it once and an interrupted copy starts over;
  - it replaces the folder's container when it no longer runs the config's
    image or mounts its filled volumes (Dev Containers reuses a container after
    `"mounts"` changes, and says nothing).

  Its header explains the rest. The image it fills from needs `sh`, `cp`, `find`
  and `flock`, which Debian has.
- **The digest appears twice** in that line, in the volume's name and in the
  label. The script stops the open unless the label pins a digest and the name
  contains it, or if an existing volume was filled from another image. A volume
  is filled only once, so a new pin must be a new volume. That is what the
  retired `latex-shared` volume lacked: its one name never changed, so it was
  never refreshed. Repositories on the same pin share one volume.
- `readonly`: `tlmgr install` cannot write to the tree, so `latex_packages.txt`
  must name every package such a repository's documents load. `volume-nocopy`
  keeps the container image's own files out of a volume that Dev Containers
  creates before the script could fill it (offline on a first open, say); the
  next open fills it.
- `docker volume ls --filter label=fill-from` lists the filled volumes, about
  330 MB each. Remove one no container uses with `docker volume rm`.
- Caches and generated fonts go to `~/.texlive<year>/texmf-var` in the
  container's home.
- List what is installed with
  `docker run --rm <ref> /opt/TinyTeX/bin/current/tlmgr list --only-installed`.

### Undoing the volume

Go back to the `type=image` mount once both are true:

- a Docker release carries the fix
  ([moby/moby#52734](https://github.com/moby/moby/pull/52734), unmerged as of
  December 2026);
- the engine the machines run ships that release (OrbStack's, on a Mac).

Until then, nothing else helps:
- **Downgrading:** every Docker with image mounts has the bug, and the
  downgrade itself restarts the engine.
- **The containerd image store, or `live-restore`:** neither survives a
  machine restart, which is what an OrbStack upgrade is.

1. **Check the new engine.** In a throwaway engine of the release, which touches
   nothing on the host, an image mount should survive an engine restart. The
   storage-driver flags match OrbStack's engine (`docker info`: overlay2):

   ```bash
   docker run -d --privileged --name imgmount-test -e DOCKER_TLS_CERTDIR= \
     docker:<version>-dind --storage-driver=overlay2 --feature containerd-snapshotter=false
   x() { docker exec imgmount-test "$@"; }
   up() { until x docker info >/dev/null 2>&1; do sleep 1; done; }
   up; x docker pull -q alpine:3
   x docker create --name sub --mount type=image,source=alpine:3,target=/m,image-subpath=etc/apk alpine:3 ls /m
   x docker create --name whole --mount type=image,source=alpine:3,target=/m alpine:3 ls /m
   x docker start -a sub; x docker start -a whole   # both list files
   docker restart imgmount-test; up
   x docker start -a sub; x docker start -a whole   # fixed: both list files again
   docker rm -f -v imgmount-test
   ```

   On Docker 29.8.2 the second `sub` fails with "cannot access path", and the
   second `whole` prints nothing. Then on a Mac itself: start a throwaway
   container with an image mount, restart OrbStack, and start it again.
2. **In each consuming repository**, put the image mount back. The label holds
   both halves of it:

   `type=volume,source=<name>,target=<dir>,readonly,volume-nocopy,volume-label=fill-from=<image>:<path>`

   becomes

   `type=image,source=<image>,target=<dir>,image-subpath=<path, without its leading />`

   Restore the config's comments too. On the next open,
   `drop-stale-container.sh` replaces the container, because it mounts a filled
   volume the config no longer names. With no `fill-from` volume in a config,
   the script's fill does nothing, so the script can stay as it is.
3. **On each machine**, remove the volumes once no container uses them:
   `docker volume ls --filter label=fill-from`, then `docker volume rm` each.
4. **Here**, put this section's snippet, the interface contract, CLAUDE.md
   (*LaTeX distribution design*, *New devcontainer checklist*) and the `latex-distro`,
   `py-dsml` and `py-sci-jupyter-torch-latex` READMEs back to `type=image`, with
   `initializeCommand` still running `drop-stale-container.sh`: it pulls a
   mounted image, which Docker never pulls itself ("No such image").

Rootless Docker 29.1.3 (Ubuntu 26.04's `docker.io`) failed to mount a digest
reference as an image ("file name too long"); Docker's own 29.10.1 mounts it.

### Updating LaTeX

`scripts/update-latex.sh` brings every LaTeX image up to today's TeX Live. It
runs on the host with `gh` and `docker` and installs nothing:

1. dispatches from-scratch builds of `latex-distro` and `latex-runtime` on
   `main` and waits for them and for the `latex-cv` build they cascade to;
2. pulls the three images;
3. prints the new digests. Repositories pin `latex-distro` (filled into a
   volume, mounted read-only) or, the CV repository, `latex-cv` by digest, so the
   new TeX reaches each as a one-line pin change (the CV repository's CI checks
   it, page count included). In a `latex-distro` mount line the digest appears
   twice, in the volume's name and in its `fill-from` label.

`--local` skips the CI part, for a second machine once the images are published.

**A new TeX Live year** (spring, once TinyTeX ships it) arrives the same way: the
from-scratch `latex-distro` build installs it, and each repository takes it
with its next pin.

## Interface contract for consuming devcontainers

Projects using these images need the following in `devcontainer.json`. TeX
comes read-only from a volume filled from `latex-distro`, pinned by digest
([Read-only from a pinned image](#read-only-from-a-pinned-image)), and
`.devcontainer/drop-stale-container.sh` is a byte-for-byte copy of
`scripts/drop-stale-container.sh`:

```jsonc
{
    "image": "ghcr.io/mk-imagine/r-stats-psy:latest",
    // Fills the TeX volume from the pinned image, once, and replaces the
    // container once it no longer runs "image" or mounts that volume.
    "initializeCommand": "sh .devcontainer/drop-stale-container.sh '${localWorkspaceFolder}'",
    "mounts": [
        "type=volume,source=latex-distro-<digest>,target=/opt/TinyTeX,readonly,volume-nocopy,volume-label=fill-from=ghcr.io/mk-imagine/latex-distro@sha256:<digest>:/opt/TinyTeX"
    ],
    "remoteEnv": {
        "PATH": "/opt/TinyTeX/bin/current:${containerEnv:PATH}"
    },
    "remoteUser": "devuser"
}
```

Images published before December 2026 (a pinned older `py-dsml`, say) still
mount the retired `latex-shared` volume in their label. They take this too:
Dev Containers merges mounts by target, and the one in `devcontainer.json`
wins. Dev Containers also reuses an existing container after `"mounts"`
changes; `drop-stale-container.sh` replaces it on the next open. A second
config in the same folder (`devcontainer.local.json`, say) passes its path as
the script's second argument.

The `current` symlink is architecture-agnostic — resolves to the correct binary directory for the host architecture.

**Do not** call `tinytex::install_tinytex()` or `apt install texlive` in consuming containers.

### Global gitignore

To share a global gitignore across all devcontainers (including remote/Codespaces environments), host the gitignore file at a stable URL (e.g., a GitHub Gist) and add a `postCreateCommand` that fetches it:

```json
{
    "postCreateCommand": "mkdir -p ~/.config/git && curl -fsSL <GITIGNORE_RAW_URL> -o ~/.config/git/ignore && git config --global core.excludesfile ~/.config/git/ignore"
}
```

This approach is portable — it works on any host without requiring a local `~/.config/git/ignore` file.

## Building locally

Every child Dockerfile pins `FROM ghcr.io/mk-imagine/<parent>:latest` — the
**published** parent, not the working tree. A plain `docker build` of a child
therefore tests the change against the last image CI published, not against a
parent edited in the same commit. To exercise a chain change locally, build each
ancestor under the tag its child expects, bottom-up:

```bash
docker build -t ghcr.io/mk-imagine/py-sci-base:latest    py-sci-base/
docker build -t ghcr.io/mk-imagine/py-sci-jupyter:latest py-sci-jupyter/
docker build -t py-dsml:local                            py-dsml/
```

Local builds are single-arch (host only); CI builds each arch natively on its
own runner, so a local pass on one architecture does not prove the other. Check the other arch
with `docker buildx build --platform linux/amd64 …` before pushing.
Each image's `smoke-test.sh` runs against a local build too; CLAUDE.md has the
command.

## Adding a new child image

### R ecosystem

1. Create `r-stats-<name>/` with `Dockerfile`, `r-packages.txt`, and `install.R`
2. The Dockerfile should `FROM ghcr.io/mk-imagine/r-stats-base:latest`
3. Copy `install.R` verbatim from `r-stats-psy` (it is identical across the R images), and add a workflow in `.github/workflows/build-r-stats-<name>.yml`
4. Add the workflow filename to the `trigger-children` matrix in `build-r-stats-base.yml`
5. Add `r-stats-<name>/smoke-test.sh`, checking what the new image adds
6. End the Dockerfile with `USER root`: `dev-entrypoint` steps down at run time (see *Runtime user* above)

### Python ecosystem

1. Create `py-sci-<name>/` with `Dockerfile` and `requirements.txt`
2. The Dockerfile should `FROM` the appropriate parent image (e.g., `ghcr.io/mk-imagine/py-sci-base:latest` or `py-sci-jupyter:latest`)
3. Add a workflow in `.github/workflows/build-py-sci-<name>.yml`
4. Add the workflow filename to the `trigger-children` matrix in the parent's workflow
5. Add `py-sci-<name>/smoke-test.sh`, checking what the new image adds
6. End the Dockerfile with `USER root`: `dev-entrypoint` steps down at run time (see *Runtime user* above)

Step 4 is the one that gets missed: a new image builds fine on its own push and
then silently never rebuilds when its parent changes. **Checks** fails a pull
request that misses it; add a row to the CI/CD table above as well.

Any package or image change also means updating the **Image dependencies**
tables above — they list inherited packages per image and nothing generates or
verifies them, so they drift silently.
