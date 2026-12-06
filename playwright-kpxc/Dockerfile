FROM python:3.13-slim

# The client half of a host-side login helper for playwright-cli. The helper
# runs this image with no network, connects its stdin and stdout to
# keepassxc-proxy (the relay KeePassXC ships for browser integration), and fills
# the login it gets back into the session's browser. See kpxc-client.py.

ENV PYTHONDONTWRITEBYTECODE=1

# 1. Debian security fixes published since the base image was built. The
#    workflow's weekly run rebuilds without the layer cache, so this runs again.
RUN apt-get update && apt-get upgrade -y && rm -rf /var/lib/apt/lists/*

# 2. Create devuser with UID 1000
RUN useradd -m -u 1000 devuser

# 3. Install Python packages
COPY requirements.txt /tmp/
RUN pip install --no-cache-dir --root-user-action=ignore -r /tmp/requirements.txt \
    && rm /tmp/requirements.txt

# 4. The client, and the directory the helper mounts the stored connection into
#    (made here because the helper runs the container with a read-only root)
COPY kpxc-client.py /usr/local/bin/kpxc-client
RUN chmod 755 /usr/local/bin/kpxc-client && mkdir -p /run/kpxc

USER devuser
WORKDIR /home/devuser
CMD ["kpxc-client", "--help"]
