FROM debian:12-slim

ENV DEBIAN_FRONTEND=noninteractive

# 1. Squid, from Debian 12's security-supported package
COPY apt-packages.txt /tmp/
RUN apt-get update && apt-get install -y --no-install-recommends \
    $(cat /tmp/apt-packages.txt) \
    && rm -rf /var/lib/apt/lists/*

# 2. Create devuser with UID 1000; Squid runs as it, never as root
RUN useradd -m -u 1000 devuser

# 3. The deny list and the entrypoint that assembles the config and runs Squid
COPY squid.conf.in /etc/pw-egress/squid.conf.in
COPY pw-egress.sh /usr/local/bin/pw-egress
RUN chmod 755 /usr/local/bin/pw-egress

USER devuser
WORKDIR /home/devuser
EXPOSE 3128
CMD ["pw-egress"]
