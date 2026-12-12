# Derived image: adds LaTeX-specific devcontainer metadata on top of the base
# Python / Jupyter / Torch image. No additional packages — LaTeX binaries come
# from the `latex-sidecar` image, which the consuming repository mounts
# read-only at /opt/TinyTeX, pinned by digest (a label cannot carry the pin's
# pull, and the pin belongs to the repository).
#
# The devcontainer.metadata LABEL lets every consuming devcontainer.json
# inherit the PATH extension, and VS Code extensions/settings
# without duplicating them per-repo.
# Spec: https://containers.dev/implementors/spec/#image-metadata

FROM ghcr.io/mk-imagine/py-sci-jupyter-torch:latest

LABEL devcontainer.metadata='[{"remoteEnv":{"PATH":"/opt/TinyTeX/bin/current:${containerEnv:PATH}"},"customizations":{"vscode":{"extensions":["James-Yu.latex-workshop","tecosaur.latex-utilities"],"settings":{"latex-workshop.latex.outDir":"%DIR%/build","latex-workshop.latex.autoBuild.run":"onFileChange","latex-workshop.latex.recipe.default":"latexmk (latexmk)","latex-workshop.view.pdf.viewer":"tab","latex-workshop.latex.clean.subfolder.enabled":true,"latex-workshop.latex.autoClean.run":"onFailed","latex-workshop.message.update.show":false}}}}]'
