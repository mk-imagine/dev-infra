# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this repo is

A collection of Docker images published to `ghcr.io/mk-imagine/` and built via GitHub Actions. All images are multi-arch (linux/amd64 + linux/arm64) except `py-torch-cuda`, which is amd64-only. Builds are triggered automatically on push to `main` when files under the relevant image directory change, and every pull request that touches an image builds and smoke-tests it without publishing anything.

There is no application code. "Building" means building a Docker image; "testing" means running the built image and checking that the thing it exists to do actually works — which is what each image's `smoke-test.sh` does, and CI runs it before anything is published. Mistakes that no build would report are the job of the **Checks** workflow (see *CI/CD*).

## Image hierarchy

```
latex-distro           ← standalone TinyTeX image, mounted read-only by repositories (pinned by digest)
latex-runtime          ← standalone minimal Debian runtime that RUNS the mounted TeX
  └── latex-cv         ← runtime + the distro's TinyTeX copied in + CV fonts; nothing mounted (second parent: latex-distro)

plantuml               ← standalone PlantUML CLI (JRE + Graphviz + pinned plantuml.jar)

playwright-cli         ← standalone Playwright CLI + headless Chromium (one container per Claude Code session)
playwright-egress      ← standalone Squid egress proxy for playwright-cli (refuses the host and local networks)
playwright-kpxc        ← standalone KeePassXC browser-protocol client for a host login helper (no network)

py-torch-cuda          ← standalone GPU/PyTorch image (CUDA wheels, amd64-only)

r-stats-base           ← rocker/r-ver:4.5.2, pandoc, radian, core R packages
  └── r-stats-psy      ← base + psychology/stats R packages

py-sci-base            ← python:3.13-slim + numpy, pandas, openpyxl
  ├── py-sci-psy       ← plotly + kaleido + chromium; LaTeX metadata; no Jupyter
  └── py-sci-jupyter   ← base + Jupyter infrastructure
        ├── py-manim   ← manim + cairo/pango/ffmpeg; LaTeX from the mounted latex-distro
        └── py-sci-jupyter-ml    ← jupyter + scikit-learn, optuna
              └── py-sci-jupyter-torch  ← ml + torch stack (CPU wheels)
                    └── py-sci-jupyter-torch-latex  ← LaTeX devcontainer metadata (no packages)
                          └── py-dsml   ← nbclient/nbformat, matplotlib/seaborn, dill, pytest, SVG rendering
```

`latex-distro` and `latex-runtime` are a pair, not a parent/child:
`latex-distro` *carries* the TeX that repositories mount read-only,
`latex-runtime` is the smallest image that *runs* LaTeX from it. Neither has a
`FROM` relationship to the other or to anything else in the repo.

`latex-cv` is the one image with two parents. It is built `FROM
latex-runtime` and copies TinyTeX out of a `FROM latex-distro AS tinytex`
stage, so a rebuild of either must rebuild it: both list it in
`trigger-children`, and Checks requires that of every `FROM` it finds. Checks
takes an image's runtime user from its **last** `FROM`, the final stage; an
earlier one is only copied from. It is also the one LaTeX image with TeX baked
in, deliberately (see *LaTeX distribution design*).

`py-sci-psy` hangs off `py-sci-base` rather than the Jupyter chain because its
consumer is script-driven: the Jupyter layer is the part it does not want, not
the torch layer. It copies the LaTeX `devcontainer.metadata` LABEL from
`py-sci-jupyter-torch-latex` rather than inheriting it, since that image sits on
the other branch of the tree — **keep the two copies in sync.** The Checks workflow fails a pull request if they differ.

`py-torch-cuda` is a separate root rather than a child of `py-sci-base`, and
**it is the one image in this repo that breaks the shared conventions.** Three
deviations, all deliberate and all documented in its Dockerfile and workflow:

| Convention | `py-torch-cuda` | Why |
|---|---|---|
| One runner per architecture, merged into a multi-arch manifest | **amd64 only, single job** | PyTorch publishes CUDA wheels for x86_64 alone. With one architecture there is nothing to merge, so the build job tags and pushes directly — no `merge` job and no architecture check. |
| `cache-from`/`cache-to: type=gha` | **no GHA cache** | The image is 8.07GB against GitHub's 10GB per-repo cache cap. In practice this repo's caches are always empty anyway — entries expire after 7 days unused and builds here are ~monthly — so the cache would never be warm, and writing 8GB of it costs upload time every build. |
| `--extra-index-url` (as in `py-sci-jupyter-torch`) | **`--index-url`** | The "extra" form leaves PyPI in the resolver path, which is how a GPU image silently gets CPU-only torch. Replacing the index makes a bad index fail loudly. |

Do not "fix" these to match the other images.

> **Ampere check when bumping the CUDA index.** CUDA 13 already dropped every
> architecture below Turing. After changing the `cu1xx` index in
> `requirements.txt`, confirm the target card's arch is still compiled in rather
> than assuming — `torch.cuda.get_arch_list()` must contain it (`sm_86` for the
> RTX 3070), or Ampere silently falls back to PTX JIT.

Child images are rebuilt automatically via `workflow_dispatch` cascade from the parent workflow's `trigger-children` job.

The Checks workflow fails any pull request that leaves a child out of its
parent's `trigger-children` matrix, so the cascade cannot quietly break.

## Building and verifying locally

Every child Dockerfile pins `FROM ghcr.io/mk-imagine/<parent>:latest` — the
**published** parent, not your working tree. A plain `docker build` of a child
therefore silently tests your change against the last image CI published, not
against the parent you just edited.

To exercise a chain change locally, build each ancestor under the tag its child
expects, bottom-up:

```bash
docker build -t ghcr.io/mk-imagine/py-sci-base:latest      py-sci-base/
docker build -t ghcr.io/mk-imagine/py-sci-jupyter:latest   py-sci-jupyter/
docker build -t py-dsml:local                              py-dsml/
```

Local builds are single-arch (host only). CI builds each arch natively on its own
runner, so an arm64-only local pass does not prove the amd64 build. To check the
other arch before pushing:

```bash
docker buildx build --platform linux/amd64 -t py-dsml:amd64 py-dsml/   # --load is single-arch only
```

Every image directory has a `smoke-test.sh` that checks what the image exists to
do rather than that files exist — `latex-distro` compiles a moloch beamer
deck, `py-sci-psy` exports a figure through chromium, `py-dsml` executes a notebook.
CI runs it inside the freshly built image before anything is published. Run it
the same way against a local build:

```bash
img=py-dsml   # any image directory
docker build -t "${img}:local" "$img/"
docker run --rm --entrypoint /bin/sh \
  -e DEVCONTAINER_METADATA="$(docker image inspect "${img}:local" --format '{{json .Config.Labels}}' | jq -r '.["devcontainer.metadata"] // ""')" \
  -v "$PWD/$img/smoke-test.sh:/smoke-test.sh:ro" \
  "${img}:local" /smoke-test.sh
```

Write `${img}:local`, not `$img:local`: zsh reads `:l` as its lowercase modifier
and silently turns the reference into `py-dsmlocal`.

A smoke test covers its own image's layer, not what it inherits; each ancestor's
test covers that. Images that carry a `devcontainer.metadata` label check it,
which is why the label is passed in — it cannot be read from inside a container.
`py-torch-cuda` checks that torch is a CUDA build, but a runner has no GPU, so
the Ampere check above stays manual.

## Adding packages

**R images**: Add the package name (with inline comment) to `r-packages.txt` in the relevant image directory. The shared `install.R` script strips comments, skips blanks, and installs only missing packages via CRAN, then re-checks and `stop()`s on any that failed — so a bad package name fails the build rather than shipping a broken image.

A package CRAN has archived cannot go in `r-packages.txt`: `install.R` will not find it in the CRAN index and stops the build. Install its last release from the CRAN archive in the image's Dockerfile instead, with the version pinned in an `ARG` and a trailing `library()` so a failed install fails the build (see `Routliers` in `r-stats-psy`).

**Python images**: Add to `requirements.txt` in the relevant image directory. `#` comments are supported (pip strips them); the existing files use them for per-package rationale.

**LaTeX (latex-distro)**: Add to `latex-distro/latex_packages.txt`. Comments, blank lines, and `.universal-darwin` entries are stripped at build time by the Dockerfile before passing to `tlmgr install`. Name every package a consumer's documents load, including ones a listed package loads itself: TeX Live declares no such dependencies (`tcolorbox` needs `environ`, `trimspaces` and `tikzfill` listed too), and a repository that mounts the TeX read-only cannot install what is missing.
Packages only the CV repository needs go in `latex-cv/latex_packages.txt`, same format.

> **A package split off upstream must be listed by name.** `tlmgr update --all`
> updates what is installed but does not install a package newly split out of
> one: hyperref 7.01u moved `nameref.sty` into its own `nameref` package, and
> after an update every document loading hyperref failed at "File
> `nameref.sty' not found". `latex-distro`'s beamer smoke test catches this kind
> of break; the fix is a line in `latex_packages.txt`, not a workaround.

> Note: `tlmgr` lives inside TinyTeX. `latex-distro` runs `tlmgr update --self
> --all` in the same layer as the package install — keep them together, or a
> cached self-update will let a stale `tlmgr` fail every install.

**System deps**: Add to `apt-packages.txt` in the relevant image directory, one
package per line.

> Unlike `r-packages.txt` and `latex_packages.txt`, **`apt-packages.txt` does not
> support comments**. The Dockerfiles pass it straight through as
> `$(cat /tmp/apt-packages.txt)` with no stripping, so a `#` and its trailing text
> would be handed to `apt-get install` as package names and fail the build. Put
> per-package rationale in the Dockerfile instead. The Checks workflow rejects a
> `#` in any `apt-packages.txt`.

> Two images opt out of the `apt-packages.txt` convention and inline their apt
> list in the Dockerfile: `latex-distro` and `latex-runtime`. Edit the `RUN
> apt-get install` block there; do not add an `apt-packages.txt` to those
> directories without also changing the Dockerfile to read it.

**Pinned versions** live in Dockerfile `ARG`/`FROM` lines, not in any list file:
`r-stats-base` (`rocker/r-ver:4.5.2`, `ARG PANDOC_VERSION`), `r-stats-psy`
(`ARG ROUTLIERS_VERSION`, `ARG DISCRIMINER_VERSION`), `py-sci-base`
(`python:3.13-slim`), `plantuml` (`ARG PLANTUML_VERSION`), `playwright-cli`
(`node:24-bookworm-slim`, `ARG PLAYWRIGHT_CLI_VERSION`). Bumping any of these
is a base-image change — expect the whole downstream chain to rebuild.

**After any package or image change, update `README.md`.** It carries the
per-image dependency tables *including inherited packages*, so adding one line to
a base image's `requirements.txt` means editing every descendant's "Inherited
from" list. Nothing generates or verifies those tables — they drift silently.

## Adding a new image

### R child image

1. Create `r-stats-<name>/` with `Dockerfile`, `r-packages.txt`, and `install.R`
2. `FROM ghcr.io/mk-imagine/r-stats-base:latest` in the Dockerfile
3. Copy `install.R` verbatim from an existing R child image (it's identical across all R images)
4. Add `.github/workflows/build-r-stats-<name>.yml` (copy an existing child workflow)
5. Add `build-r-stats-<name>.yml` to the `trigger-children` matrix in `build-r-stats-base.yml`
6. Add `r-stats-<name>/smoke-test.sh`, checking what the new image adds, and copy
   the dev-entrypoint prelude and user check from an existing child's
7. End the Dockerfile with `USER root` (see *User inside containers*)

### Python child image

1. Create `py-sci-<name>/` with `Dockerfile` and `requirements.txt`
2. `FROM` the appropriate parent image
3. Add `.github/workflows/build-py-sci-<name>.yml`
4. Add the workflow filename to the `trigger-children` matrix in the parent's workflow
5. Add `py-sci-<name>/smoke-test.sh`, checking what the new image adds, and copy
   the dev-entrypoint prelude and user check from an existing child's
6. End the Dockerfile with `USER root` (see *User inside containers*)

Step 4/5 is the one that gets forgotten — a new image builds fine on its own push
and then never rebuilds when its parent changes. The Checks workflow now fails any
pull request that misses it.

## CI/CD

Workflows live in `.github/workflows/`, one per image. All are structurally identical except `build-py-torch-cuda.yml` (see the table above) and `build-playwright-cli.yml`, `build-playwright-egress.yml` and `build-playwright-kpxc.yml`, which each add one step, the egress and kpxc ones also rebuilding weekly from scratch (see *Playwright CLI image*), and the three LaTeX workflows (`build-latex-distro.yml`, `build-latex-runtime.yml`, `build-latex-cv.yml`), whose dispatched runs build without the layer cache (see *Updating LaTeX*). Each triggers on a `push` to `main` or a `pull_request` that touches its image directory or its own workflow file, plus `workflow_dispatch`, and runs:

- **`build`** — a matrix with one job per architecture, each on a runner *of* that architecture (`ubuntu-latest` for amd64, `ubuntu-24.04-arm` for arm64). There is no QEMU anywhere in this repo. Each leg builds into the runner's Docker and runs `<image>/smoke-test.sh` inside it; only if that passes does it push the image **untagged, by digest** and upload the digest as an artifact. The push rebuilds from the builder's cache, so the pushed layers are the tested ones.
- **`merge`** — binds both digests into one manifest list, applies `latest` and the short SHA, then fails the run unless `linux/amd64` and `linux/arm64` are both present in the published manifest.
- **`trigger-children`** (only where an image has children) — `needs: merge`, so a child starts only after the parent's new tag exists. Hanging it off `build` instead would let the child pull the previous parent.

Tags therefore appear only once every leg has built and passed its smoke test; a failed leg leaves `latest` where it was.

**Pull requests publish nothing.** Login, every push step, `merge` and `trigger-children` are skipped, so a PR run builds and smoke-tests both architectures and stops. PR runs read `main`'s layer cache but never write to it: a PR's cache entries are invisible to `main` yet count against the same 10GB cap. A newer push to a PR cancels its run in progress; runs on `main` queue instead, because cancelling one could stop it between a leg's push and the tag.

A child's PR build pulls the **published** parent, not a parent changed in the same PR (see *Building and verifying locally*), so a PR that changes both can fail the child's build until the parent is on `main`.

Because each workflow file is in its own `paths:`, a PR or merge that edits many workflows builds every one of those images, and on `main` parents also dispatch their children. The dispatched run queues behind the push-triggered one and finishes last, so each child's final `latest` is built on its new parent.

> **Untagged registry versions are not debris.** Because the legs push by digest,
> every build leaves untagged versions on the package page — they are the
> per-architecture manifests that `latest` points at. **Never run a generic
> "delete untagged versions" cleanup**: it deletes the images behind every
> multi-arch tag.

Layer caching is GitHub Actions cache (`type=gha`, `mode=max`), scoped per image *and* per platform so the two legs do not evict each other.

When copying a workflow for a new image, these are what must change:

| Where | Value |
|---|---|
| `name:` | `Build <image>` |
| `on.push.paths` **and** `on.pull_request.paths` | `"<image>/**"` and `".github/workflows/build-<image>.yml"` |
| `env.IMAGE` | `ghcr.io/mk-imagine/<image>` |
| `build` → `context:` (both build steps) | `<image>` |
| `build` → `Smoke test` | `$GITHUB_WORKSPACE/<image>/smoke-test.sh` |
| `build` → `cache-from` **and** `cache-to` | `scope=<image>-…` (inside a `format()` expression in `cache-to`) |
| `trigger-children` | present only if the image has children; lists their workflow files |

**The cache scope is the one that fails silently.** Leave another image's name in `scope=` and the two images share one cache and evict each other's layers on every build — no error, just builds that never get faster. The Checks workflow rejects it.

Manual rebuild: `gh workflow run build-<name>.yml`, or the GitHub Actions UI "Run workflow" button. For `playwright-egress` and `playwright-kpxc` a manual run skips the layer cache, like their weekly runs; so does any dispatched run of the three LaTeX workflows, a cascade included.

### Checks

`.github/workflows/checks.yml` runs on every pull request and every push to `main`, with no path filter, in under a minute:

| Step | Catches |
|---|---|
| `actionlint` | workflow syntax and expression errors, and shellcheck findings inside `run:` blocks |
| `shellcheck` | problems in every tracked `*.sh` |
| `.github/scripts/check-repo.py` | a cache entry with no scope, or a scope naming another image or missing its platform; any cache on `py-torch-cuda`; a build matrix missing an architecture or its native runner, or a build job not using it; a child missing from its parent's `trigger-children`, or a listed child not built `FROM` that parent; `trigger-children` needing `build` instead of `merge`; a workflow whose `paths:` omit its own directory or file, or that runs another image's smoke test; an image without `smoke-test.sh`; the two copies of the LaTeX `devcontainer.metadata` label drifting apart; a `#` in any `apt-packages.txt`; a `setup-buildx-action` step that does not start BuildKit from `mirror.gcr.io` or make it BuildKit's mirror for `docker.io` |

Having no path filter is what lets it be a **required status check**. The per-image build workflows cannot be: on a pull request outside their paths they never start, and a required check that never starts blocks the PR forever. Its verdict depends only on the repository, but its tools are fetched at run time — pinned images from their copies on ghcr.io (see *Copied images*), PyYAML from PyPI — so a registry outage fails the run outright rather than changing its verdict; rerun it.

`.github/workflows/check-tex-packages.yml` confirms every name in `latex-distro/latex_packages.txt` and `latex-cv/latex_packages.txt` exists in the TeX Live repository both install from, by reading that repository's package database directly — `tlmgr info` answers from a local copy and can report a removed package as present. It runs when the list changes and weekly, because TeX Live changes with no commit here: `l3backend` was folded into `l3kernel` between two `latex-distro` builds. It stays out of Checks so a mirror outage cannot block unrelated pull requests. GitHub emails a scheduled run's failure to whoever last edited its `cron:` line.

`.github/workflows/check-playwright-cli-version.yml` fails while npm has a newer `@playwright/cli` than `playwright-cli/Dockerfile` pins. Each release pins its own Chromium, and that Chromium runs untrusted pages with its own sandbox off, so a stale pin is a stale browser that no commit here would reveal. It runs when the Dockerfile changes and weekly, and stays out of Checks for the same reason as the TeX check: a registry outage or a new upstream release must not block unrelated pull requests.

The same checks, locally from the repository root, with nothing installed on the host:

```bash
docker run --rm -v "$PWD":/repo -w /repo ghcr.io/mk-imagine/actionlint:1.7.12
git ls-files -z '*.sh' | xargs -0 docker run --rm -v "$PWD":/mnt -w /mnt ghcr.io/mk-imagine/shellcheck:v0.11.0
docker run --rm -v "$PWD":/repo -w /repo ghcr.io/mk-imagine/python:3.13.18-slim \
  sh -c 'pip install -q --root-user-action=ignore "pyyaml>=6,<7" && python .github/scripts/check-repo.py'
sh .github/scripts/check-tex-packages.sh
sh .github/scripts/check-playwright-cli-version.sh
```

### Copied images

`.github/workflows/copy-images.yml` copies the Docker Hub images that CI runs as
tools (shellcheck, actionlint, Terraform, and the Python that runs
`check-repo.py`) to `ghcr.io/mk-imagine/<name>:<tag>`, unchanged and with the
same digest. GitHub's shared runners keep hitting Docker Hub's anonymous pull
limit: `429 Too Many Requests` failed Checks here, and in other repositories
pulling the same tools, on runs with nothing wrong in them. Anyone can pull the
copies without logging in, CI in other repositories included.

`.github/copied-images.txt` lists them, one `<Docker Hub repository>:<tag>@<digest>`
a line, the digest being the multi-arch index's. A copy keeps the repository's
last part, the tag and the digest: `koalaman/shellcheck:v0.11.0@sha256:…`
becomes `ghcr.io/mk-imagine/shellcheck:v0.11.0`. The workflow reads from
`mirror.gcr.io`, Google's cache of Docker Hub, and from Docker Hub when the
cache does not answer (a notice says why); skopeo checks the copy against the
digest either way.
It runs when the list or the workflow changes. A pull request checks each line
(the format, the digest on either registry, linux/amd64 and linux/arm64 both in
it, no name an image here is built under) and copies nothing; the push to
`main` copies. A warning means upstream's tag now names another digest, as
Python's tags do after each Debian rebuild; the copy stays at its pin.

To change a version, add a line, merge, then change the reference where it is
used: the tag in `checks.yml` and the commands above, and in other repositories,
which pin `<copy>:<tag>@<digest>` because they do not control this one. Removing
a line does not delete its copy.

### Docker Hub mirror

Image builds reach Docker Hub through `mirror.gcr.io`, Google's cache of it, for
the same reason as the copies: GitHub's shared runners keep hitting Docker Hub's
per-IP limits. Every `setup-buildx-action` step sets two things:

- `driver-opts: image=mirror.gcr.io/moby/buildkit:buildx-stable-1` starts
  BuildKit from the cache rather than from Docker Hub.
- `buildkitd-config-inline` makes `mirror.gcr.io` BuildKit's mirror for
  `docker.io`, so `FROM python:3.13-slim` and the other Docker Hub bases come
  from the cache. BuildKit falls back to Docker Hub when the mirror does not
  answer, and logs `trying next host`.

Checks fails a step without either. The `FROM` lines still name Docker Hub
images: the cache serves the same digests, and a local build pulls from Docker
Hub as before.

Two limits. BuildKit's own image has no fallback, so when `mirror.gcr.io` is
down the setup step fails. And the cache can lag a tag Docker Hub has just
rebuilt: `playwright-egress` and `playwright-kpxc` run `apt-get upgrade`, so
their weekly rebuilds get Debian's fixes even on a base the cache has not yet
refreshed.

## Playwright CLI image

`playwright-cli` and `playwright-egress` are the container half of a pair. The
host half lives in a separate, private repository: a `playwright-cli` shim on the
host `PATH` that starts, per Claude Code session and project, an `--internal`
Docker network with no route out, a `playwright-cli` container on it, and a
`playwright-egress` proxy on it and on a shared egress network, then forwards
each command with `docker exec <container> pw-exec …`; a SessionEnd hook that
removes the session's containers and network; and a sync script that copies the
CLI's skill out of the image (`/opt/playwright-cli/skill/`) and pins the image
digests. Claude itself stays on the host. A third image, `playwright-kpxc`,
serves a host login helper in the same repository, which fetches a login from
KeePassXC and fills it through `pw-exec fill-secret`, or answers a page's passkey
request through `pw-exec passkey-answer`.

The proxy exists because Chromium's local-network protection blocks a page's own
requests to the host (fetch, images, iframes) but not top-level navigations the
page starts (timer, meta refresh, link click, `window.open`): without it, any
visited page could send requests to services listening on the host through
`host.docker.internal`.

What `playwright-cli` promises the shim, all checked by its smoke test:

- **`pw-exec`** records each call in `/tmp/pw-heartbeat` and refuses `close-all`
  and `kill-all`, which would close the browsers of other agents sharing the
  container. It finds the command with the CLI's own `parseArgs`; do not
  replace that with a shell scan of the arguments, which reads the `true` in
  `--json true close-all` as the command and lets `close-all` through.
- **`pw-exec fill-secret <target>`** runs `pw-fill-secret`, which fills the
  text on stdin and never puts it on a command line: it runs the CLI's entry
  point in-process with `process.argv` set in memory, so `/proc/<pid>/cmdline`
  (what `ps` and `docker top` read) holds only the target. Do not "simplify" it
  to spawning `playwright-cli fill <target> <text>`. It passes `--raw` and
  redacts the text from anything the CLI prints. The smoke test puts a recording
  `playwright-cli` first on `PATH` and scans `/proc` to catch a regression.
- **Passkey requests never freeze a page.** Unhandled, a passkey request
  (`navigator.credentials.get` with `publicKey`) never settles in headless
  Chromium, even past its timeout, and the page stops taking input. The image
  sets `PLAYWRIGHT_MCP_INIT_SCRIPT` to `pw-passkey.js`, which every page loads
  first: it holds the top page's request for a host helper
  (`window.__pwPasskey.pending()`, `.answer()`, `.cancel()`) and rejects it with
  `NotAllowedError` after the page's timeout (clamped to 10 s–10 min) or on
  its `AbortSignal`. Autofill (`mediation: "conditional"`) requests, requests
  from frames, and requests whose rpId is not the page's domain go to Chromium
  unchanged. `answer()` takes only an answer whose clientDataJSON names the
  held challenge and origin.
- **The top page sees a platform authenticator.** `pw-passkey.js` makes
  `PublicKeyCredential.isUserVerifyingPlatformAuthenticatorAvailable()` true
  and adds `userVerifyingPlatformAuthenticator` and `passkeyPlatformAuthenticator`
  to `getClientCapabilities()`: KeePassXC holds the passkeys and verifies the
  user by unlocking. Headless Chromium reports none, and sites that offer a
  passkey only on such a device (Duo's "Use device verification") fall back to
  phone pushes. A site that sees one may offer to enroll a passkey, and
  `navigator.credentials.create` with `publicKey` never settles here either, so
  it is refused at once with `NotAllowedError`, as a dismissed dialog would;
  nothing creates passkeys. Conditional (passkey upgrade) creation goes to
  Chromium, which refuses it at once itself. Frames keep Chromium's answers,
  since their requests are not held.
- **`pw-exec passkey-answer`** runs `pw-passkey-answer`, which hands the answer
  on stdin to the page the way `fill-secret` fills a password: in-process, off
  every command line, redacted from output. It exits 0 only if the page took
  the answer. The smoke test catches a held autofill request, a missing
  challenge check, a missing timeout floor and an answer on a command line.
- **`pw-idle-watchdog`** is the main process and exits after `PW_IDLE_TIMEOUT`
  seconds (default 7200) without a call. With `--rm`, that removes the
  container when the SessionEnd hook never ran (crash, `kill -9`).
- **Settings are environment variables**, which outrank any `cli.config.json`:
  `NO_UPDATE_NOTIFIER=1` keeps the CLI from advising the agent to
  `npm install -g`; `PLAYWRIGHT_MCP_FILE_PATHS=absolute` prints paths the host
  can open, since the shim mounts the output directory at the same path.
- **It works under the shim's flags**: read-only root, tmpfs `/tmp` and home,
  no capabilities, `no-new-privileges`, 4g memory, 2048 pids. Browsers live in
  `/ms-playwright` so the tmpfs home does not hide them.

What `playwright-egress` promises the shim, all checked by its smoke test:

- **It refuses every local destination by resolved address**: `0.0.0.0/8`
  (OrbStack's host alias `0.250.250.254`), private and CGNAT ranges (Docker
  Desktop's `192.168.65.254`), loopback, link-local, benchmarking,
  multicast/reserved, and the IPv6 equivalents, so a public name that resolves
  to one is refused too. Do not narrow the list to named hosts.
- **Host ports open only by name, only when listed.** `PW_HOST_PORTS` sets
  them at start and `pw-egress set-ports` replaces them in the running proxy,
  effective from the next request: Squid asks `pw-egress optin-helper`, which
  reads `/tmp/pw-host-ports` on each request to the host's name, so nothing
  reloads and the browser's connection to the proxy never drops. The name ACL is
  `dstdomain -n` (`PW_HOST_NAME`, default `host.docker.internal`); do not drop
  `-n`: without it Squid looks up a raw-IP URL's name in reverse DNS, and the
  host's address would match the name.
- **It exits once its browser is gone** (`PW_BROWSER_HOST` stops resolving),
  so `--rm` removes it after the browser's idle watchdog or a lost hook.
- **It works under the shim's flags**: read-only root, tmpfs `/tmp`, no
  capabilities (Squid's ICMP `pinger` is off for that reason), 256m memory,
  256 pids, running as `devuser`.

What `playwright-kpxc` promises the host's login helper, all checked by its
smoke test against a stand-in for KeePassXC that speaks the same encrypted
protocol:

- **A password reaches the helper only in a `relay` frame.** Every stdout
  frame without a top-level `relay` key goes on to KeePassXC; stderr status
  never carries a password or the connection key.
- **It locks the database right after fetching**, and only after the selected
  database accepted the connection, so it never locks a database the
  connection was not made in.
- **It reads KeePassXC's replies as one stream.** KeePassXC writes compact
  JSON messages with nothing between them, and `keepassxc-proxy` frames
  whatever one socket read returned, so a frame can hold several messages (the
  `database-locked` notice and the reply to `lock-database` often arrive
  together) or part of one. The smoke test sends coalesced and split frames.
- **`passkey` sends KeePassXC only a page's https origin and the publicKey
  fields KeePassXC reads**, refusing anything else before contacting it.
  KeePassXC checks the rpId against the origin and signs the challenge itself;
  the answer reaches the helper only in a `relay` frame, and the database is
  locked afterwards, as for `login`.
- **It refuses a reply whose nonce is not the request's plus one** before
  using anything in it.
- **It waits for the user to unlock.** KeePassXC answers a locked database at
  once (error 1), after bringing up its unlock window, and announces the unlock
  later with an unrequested `database-unlocked` notice; `connect`, `login` and
  `passkey` wait for that notice and ask again. The helper's timeout bounds the wait.
- **It works under the helper's flags**: no network, read-only root, tmpfs
  `/tmp`, no capabilities, 128m memory, 64 pids. The stored connection is
  mounted read-only at `/run/kpxc/connection.json`, a directory the image makes
  because the root is read-only.

**`build-playwright-cli.yml`, `build-playwright-egress.yml` and
`build-playwright-kpxc.yml` deviate from the shared workflow:** a second smoke
step runs the same `smoke-test.sh` under the flags the host side starts the
container with (the shim's, or for `playwright-kpxc` the login helper's). Keep
those flag lists identical to the host's; a change on one side alone means CI
tests a container nobody runs.

**`build-playwright-egress.yml` and `build-playwright-kpxc.yml` also rebuild
every Monday, from scratch.** The proxy is the browser's only way out and the
client handles passwords, and Debian and the Python image publish security
fixes with no commit here. Both Dockerfiles run `apt-get upgrade` (base tags are
rebuilt only every few weeks), and scheduled and manual runs build with
`no-cache`, then push without reading the GHA cache: that cache holds last
week's layers under the same keys, and the builder's own cache holds the layers
the smoke tests just ran. A pushed rebuild moves `latest` and the commit's
short-SHA tag. `pynacl` stays at its pinned version; a rebuild does not bump it. The host runs the digests in its lock, so a rebuild
reaches the host only when the sync script repins it; the shim warns once a
pinned image is 30 days old.
`playwright-egress/smoke-test.sh` re-runs itself under bash, which it needs for
`/dev/tcp`, because CI starts every smoke test with `/bin/sh`.

Do not add the Chromium headless shell back (the CLI drives full Chromium even
when headless) or a display server (the containers are headless by design;
`--headed` fails). Chromium runs with `--no-sandbox`, Playwright's default, so
the container is the only sandbox — which is why the weekly version check
exists.

## LaTeX distribution design

TinyTeX is baked into the image at `/opt/TinyTeX` during build, ready to use as it stands: the build makes the `bin/current` symlink to the arch-specific binary dir, and deletes TinyTeX's `TEXMFVAR = $TEXMFSYSVAR` so caches and generated fonts go to `~/.texlive<year>/texmf-var` wherever the tree is read-only. Nothing runs the image.

Consuming devcontainers pin `latex-distro` by digest and mount its `/opt/TinyTeX` read-only at the same path from a named volume filled once from the pinned image (`type=volume,source=latex-distro-<digest>,...,readonly,volume-nocopy,volume-label=fill-from=<image>:/opt/TinyTeX`; README, "Read-only from a pinned image"), and prepend `/opt/TinyTeX/bin/current` to `PATH`. `scripts/drop-stale-container.sh`, copied byte for byte into each repository's `.devcontainer/` and run as `initializeCommand`, pulls the image and fills the volume. Not `--mount type=image`: Docker loses image mounts when its engine restarts (moby/moby#50999), and a container made before the restart cannot start again. Go back to it only as the README's "Undoing the volume" says. Nothing can be installed into that tree, so `latex_packages.txt` must cover every document those repositories build. The smoke test mounts the tree read-only with `--mount type=image`, which is sound for a container that never outlives the engine, and LuaLaTeX is its check that nothing writes into the tree. Do not call `tinytex::install_tinytex()` or install system `texlive` in consuming images.

The `latex-shared` named volume the old `latex-sidecar` image used to fill is retired (Dec 2026): each machine filled it once and never refreshed it, so machines drifted apart. Images published before then still mount it in their label; a repository's own mount at the same target replaces it.

Until December 2026, `latex-distro` was `latex-sidecar` and `latex-runtime` was `latex-base`. Both old packages stay in the registry, unchanged, because repositories pin them by digest; they get no new builds. A repository moves to the new names with its next pin change, which also changes the path in its `fill-from` label from `/opt/staging/TinyTeX` to `/opt/TinyTeX`.

**`latex-cv` is the deliberate exception**, the one image with TeX baked in. It
predates the read-only mount and solved the same problem: a different revision
can move a line break, and the CV repository's CI fails its resume past two
pages, so that repository needs identical TeX on its machine and in CI, and
pins `latex-cv` by digest. It copies `latex-distro`'s TinyTeX rather than
installing its own, makes the `bin/current` symlink at build time, runs only
`tlmgr update --self` (package updates stay with `latex-distro`), and installs
its own list. Never mount anything at `/opt/TinyTeX` on it: that would hide the baked TeX.

### Updating LaTeX

`scripts/update-latex.sh` is the one way TeX packages are updated: it dispatches
from-scratch builds of `latex-distro` and `latex-runtime` on `main` (each
cascades to `latex-cv`), waits for all three, pulls them, and prints the
digests to pin. `--local` only pulls. Each repository then takes the new TeX as
a one-line pin change.

A new TeX Live year needs no change here: the next from-scratch `latex-distro`
build installs it, and `latex-cv` follows through the cascade (its `tlmgr
update --self` fails until then, loudly).

## py-dsml and Google Colab

`py-dsml` is pinned to Colab's default runtime: every installed Python package
Colab also has gets Colab's exact version, inherited ones included. The versions
live in `py-dsml/colab-constraints.txt`, generated by `py-dsml/colab-pins.py`
from Google's published `pip freeze` (`googlecolab/backend-info`); never edit it
by hand, and never pin a Colab package in `requirements.txt`. Regenerate in
Docker, then review the diff:

```bash
docker run --rm -v "$PWD":/repo -w /repo python:3.13-slim python3 -I py-dsml/colab-pins.py update
```

The weekly **Check Colab pins** workflow (`check-colab-pins.yml`) fails once
Colab's default has moved on and lists the changes. The smoke test fails the
build if any package differs from the constraints. Details in
`py-dsml/README.md`, *Pinned to Google Colab*.

## Devcontainer metadata

`py-sci-jupyter-torch-latex` and `py-manim` carry a `devcontainer.metadata`
LABEL so consuming `devcontainer.json` files inherit the `PATH` and VS Code
extensions without duplicating them per-repo. The label mounts nothing: each
repository declares its own TeX volume, pinned per repository. Those images also set
`ENV PATH` directly, because the LABEL only applies under a devcontainer — a
plain `docker run` would otherwise not find the TinyTeX binaries.

The LaTeX `remoteEnv` interpolates `${containerEnv:PATH}`, so it composes with a
descendant's `ENV PATH` rather than overwriting it (see `py-dsml`, which prepends
`~/.local/bin` this way).

### New devcontainer checklist

1. Add a `postCreateCommand` that curls the global gitignore from the gist and configures git to use it:
   ```
   "postCreateCommand": "mkdir -p ~/.config/git && curl -fsSL https://gist.githubusercontent.com/mk-imagine/cf71d040d468af090a7fe65568470a09/raw/ignore -o ~/.config/git/ignore && git config --global core.excludesfile ~/.config/git/ignore"
   ```
2. If the project uses LaTeX, mount `latex-distro`'s TeX read-only from a volume filled from the image pinned by digest, add the `PATH` entry, and copy `scripts/drop-stale-container.sh` byte for byte into `.devcontainer/` to run as `initializeCommand` (README, "Interface contract for consuming devcontainers"). On an older image whose label still mounts the retired `latex-shared` volume, the config's mount at the same target replaces it.
3. Set `"remoteUser": "devuser"`.

## User inside containers

All images create `devuser` with UID 1000, the usual owner of a bind-mounted
repository. R package installs run as `devuser` (site-library is
chowned to it). Python installs run as root (pip into system site-packages).

Every image that works on bind-mounted files (all but `latex-distro`,
`playwright-egress` and `playwright-kpxc`, which mount nothing of the host's)
**starts as root** and steps down in `/usr/local/bin/dev-entrypoint`:

- On a normal Docker host (Docker Desktop, the CI runners), container root is
  the host's root, and the command runs as `devuser`, as when these images set
  `USER devuser`. A `pip install` inside a *running* container therefore still
  falls back to the user scheme and lands console scripts in `~/.local/bin`.
- Under rootless Docker, container root is the unprivileged host user who runs
  Docker and owns the mounted files, while `devuser` maps to a subordinate ID
  that owns none of them and can't write them. There the command stays root,
  which on the host is that user and nothing more. The entrypoint tells the two
  apart by the first line of `/proc/self/uid_map`, which reads `0 0 4294967295`
  only when container root is the host's root.
- `HOME` is `/home/devuser` either way.

What starting as root changes for callers:

- `--user 0` (or `root`) no longer gives root: the image starts as root either
  way, and the entrypoint steps down. Pass `-e DEV_ENTRYPOINT_STAY=1` for a
  command that needs root.
- Whatever skips the entrypoint runs as root: `--entrypoint`, and `docker exec`
  (add `-u devuser`). `playwright-cli`'s `pw-exec`, which the host shim runs
  through `docker exec`, steps down by itself.
- Stepping down needs `SETUID` and `SETGID`. A container run with
  `--cap-drop=ALL` must add those two back, as the `playwright-cli` shim does;
  the process has no capabilities left afterwards.
- A devcontainer whose config sets no `remoteUser` would open its terminals as
  root; the checklist above sets `"remoteUser": "devuser"`.

The six standalone images (`py-sci-base`, `latex-runtime`, `plantuml`,
`r-stats-base`, `py-torch-cuda`, `playwright-cli`) each keep a copy of
`dev-entrypoint` and end with `ENV HOME`, `USER root` and the `ENTRYPOINT`.
Setting `ENTRYPOINT` clears the base image's `CMD`, so each restates it. Their
children inherit the entrypoint and end with `USER root`, after any steps they
run as `devuser`; a container that starts as anyone but root passes straight
through the entrypoint, so a child left ending `USER devuser` would quietly run
as `devuser` everywhere. Checks fails a pull request if the copies differ, if an
image with a copy has no `ENTRYPOINT` running it, or if an image under one ends
as another user. Every smoke test re-runs itself through `dev-entrypoint`, so
its checks run as the user a real run gets, and checks that user: `devuser` on a
normal Docker host such as CI's, root under rootless Docker.

## Repo notes

`.history/` directories are local VS Code Local History artifacts, ignored via
the user's global gitignore rather than this repo's. They are not source — do not
read them for current state or add them to the tree.

`.gitignore` here exists solely to negate a global `CLAUDE.md` ignore rule so
this file stays in version control.
