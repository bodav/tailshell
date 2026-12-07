# tailshell — outbound SSH over Tailscale userspace networking
#
# Extends the official Tailscale image with an SSH client wired to Tailscale's
# local SOCKS5 proxy, so `ssh user@tailnet-host` works out of the box while the
# container runs in userspace networking mode (no TUN device, no NET_ADMIN).
#
# The base image's ENTRYPOINT/CMD are intentionally left untouched so that
# containerboot keeps managing TS_AUTHKEY, TS_STATE_DIR and TS_EXTRA_ARGS.

FROM tailscale/tailscale:latest

# openssh-client -> the `ssh` binary (and ssh_config.d support)
# netcat-openbsd -> `nc` with SOCKS5 support (-X 5 -x host:port)
RUN apk add --no-cache openssh-client netcat-openbsd

# Run Tailscale without a TUN device and expose the local SOCKS5 proxy that
# the SSH ProxyCommand below dials through.
ENV TS_USERSPACE=true \
    TS_SOCKS5_SERVER=localhost:1055

# System-wide SSH proxy configuration. Because this lives in /etc/ssh, every
# user and every non-interactive invocation tunnels through Tailscale — no
# per-user ~/.ssh/config required. The stock Alpine /etc/ssh/ssh_config
# (shipped by openssh-client-common) ends with:
#
#     Include /etc/ssh/ssh_config.d/*.conf
#
# so any matching drop-in here is read by every ssh invocation. The Include is
# placed before the commented-out defaults, so our ProxyCommand wins.
RUN mkdir -p /etc/ssh/ssh_config.d \
    && printf 'Host *\n  ProxyCommand nc -X 5 -x localhost:1055 %%h %%p\n' \
       > /etc/ssh/ssh_config.d/tailscale-proxy.conf \
    && chmod 0644 /etc/ssh/ssh_config.d/tailscale-proxy.conf

# Build-time sanity checks:
#  1. the system ssh_config actually includes our drop-in directory
#  2. the SSH client parses the config and resolves our ProxyCommand
# Both are fatal if they regress (e.g. a base-image OpenSSH upgrade).
RUN grep -q '^Include /etc/ssh/ssh_config.d/\*\.conf' /etc/ssh/ssh_config \
    && ssh -G example.com 2>/dev/null \
       | grep -qi '^proxycommand nc -X 5 -x localhost:1055' \
    && command -v ssh nc > /dev/null

# NOTE: no ENTRYPOINT / CMD override — containerboot from the base image stays
# in charge of the tailscaled lifecycle.
