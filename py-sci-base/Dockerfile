FROM python:3.13-slim

# 1. Install system dependencies
COPY apt-packages.txt /tmp/
RUN apt-get update && apt-get install -y --no-install-recommends \
    $(cat /tmp/apt-packages.txt) \
    && rm -rf /var/lib/apt/lists/*

# 2. Create devuser with UID 1000
RUN useradd -m -u 1000 devuser

# 3. Install Python packages
COPY requirements.txt /tmp/
RUN pip install --no-cache-dir -r /tmp/requirements.txt

# Start as root: dev-entrypoint steps down to devuser on a normal Docker host
# and stays root under rootless Docker, where root is the host user who owns
# the mounted files ("User inside containers" in CLAUDE.md).
COPY --chmod=755 dev-entrypoint /usr/local/bin/dev-entrypoint
ENV HOME=/home/devuser
USER root
ENTRYPOINT ["/usr/local/bin/dev-entrypoint"]
# Setting ENTRYPOINT clears the CMD inherited from the base image.
CMD ["python3"]
