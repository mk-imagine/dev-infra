FROM ghcr.io/mk-imagine/py-sci-jupyter-ml:latest

USER root
COPY requirements.txt /tmp/
RUN pip install --no-cache-dir -r /tmp/requirements.txt

# Start as root, like py-sci-base: its dev-entrypoint steps down at run time.
USER root
