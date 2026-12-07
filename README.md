# tailshell

A minimal container that can SSH **out** to other machines on your tailnet while
running Tailscale in [userspace networking mode][userspace].

No TUN device, no `NET_ADMIN`, no `--privileged`. Tailscale exposes a local
SOCKS5 proxy and the SSH client is configured system-wide to tunnel through it.

[userspace]: https://tailscale.com/kb/1112/userspace-networking

## What it does

| Layer | Behaviour |
| --- | --- |
| Base | `tailscale/tailscale:latest`, unmodified `ENTRYPOINT`/`CMD` |
| `containerboot` | Still manages `TS_AUTHKEY`, `TS_STATE_DIR`, `TS_EXTRA_ARGS` |
| Networking | `TS_USERSPACE=true` — no kernel TUN device needed |
| Proxy | `TS_SOCKS5_SERVER=localhost:1055` |
| SSH | `/etc/ssh/ssh_config.d/tailscale-proxy.conf` sends `Host *` through the proxy |

The SSH drop-in contains exactly:

```ssh-config
Host *
  ProxyCommand nc -X 5 -x localhost:1055 %h %p
```

Because it lives in `/etc/ssh/ssh_config.d/`, it applies to **every** user and
every non-interactive `ssh`/`scp`/`sftp` call — no per-user `~/.ssh/config`
needed.

## Build

### From the published image (no build required)

CI publishes multi-arch images to GitHub Container Registry on every push to
`main` and on `vX.Y.Z` tags:

```sh
docker pull ghcr.io/bodav/tailshell:latest
```

### Build it yourself

```sh
docker build -f Containerfile -t tailshell:latest .
# or
podman build -f Containerfile -t tailshell:latest .
```

### Continuous integration

`.github/workflows/build.yml` builds the `Containerfile` and pushes to
`ghcr.io/<owner>/tailshell`:

| Trigger | Platforms | Tags |
| --- | --- | --- |
| Push to `main` | `amd64`, `arm64` | `latest`, `edge`, `main` |
| Tag `vX.Y.Z` | `amd64`, `arm64` | `vX.Y.Z`, `X.Y` |
| Pull request | `amd64` | build only, not pushed |
| Manual dispatch | `amd64`, `arm64` | same as `main` |

A follow-up `verify` job rebuilds the image and asserts the contract this
project promises — `ssh`/`nc` present, `TS_USERSPACE`/`TS_SOCKS5_SERVER`
defaults set, the `0644` drop-in in place, and `ssh -G` resolving the
ProxyCommand — so a regression in the base image fails CI rather than shipping
silently.

## Run

### Plain Docker / Podman

```sh
docker run -d \
  --name tailshell \
  --restart unless-stopped \
  -e TS_AUTHKEY="tskey-auth-xxxxxxxxxxxx-xxxxxxxxxxxxxxxxxxxxxxxx" \
  -e TS_STATE_DIR=/var/lib/tailscale \
  -e TS_USERSPACE=true \
  -e TS_SOCKS5_SERVER=localhost:1055 \
  -v tailscale-state:/var/lib/tailscale \
  tailshell:latest
```

`TS_USERSPACE` and `TS_SOCKS5_SERVER` already default to these values via `ENV`
in the image, so they are shown only for clarity.

`TS_AUTHKEY` is required the first time. Once the state volume is populated the
node stays authenticated across restarts and the key can be omitted.

### Docker Compose

```sh
export TS_AUTHKEY="tskey-auth-xxxxxxxxxxxx-xxxxxxxxxxxxxxxxxxxxxxxx"
docker compose up -d --build
```

`docker-compose.yml` also sets `TS_HOSTNAME` and
`TS_EXTRA_ARGS=--accept-routes --accept-dns=false`; both are overridable from
your environment or a `.env` file.

### Verify the node is up

```sh
docker exec tailshell tailscale status
```

You should see the tailnet peer list. If it reports "Logged out", the auth key
was missing, expired, or already used (use a reusable, non-ephemeral key).

## Usage

Open an interactive SSH session to any tailnet machine straight from the host:

```sh
docker exec -it tailshell ssh user@my-tailnet-host
```

Other forms work the same way, because the proxy is configured globally:

```sh
docker exec -it tailshell ssh user@100.101.102.103   # MagicDNS or IP
docker exec -it tailshell scp ./file user@host:/tmp/
docker exec -it tailshell sftp user@host
```

`~/.ssh/authorized_keys` on the **target** machine still governs login, so pass
a key if the target requires one:

```sh
docker cp ~/.ssh/id_ed25519 tailshell:/root/.ssh/id_ed25519
docker exec -it tailshell chmod 600 /root/.ssh/id_ed25519
docker exec -it tailshell ssh user@my-tailnet-host
```

Add `-o StrictHostKeyChecking=accept-new` on the first connection if you want to
skip the host-key prompt.

## Troubleshooting

**`nc: connect to localhost port 1055 failed`** — `tailscaled` is not up yet, or
the container is not authenticated. Check `docker exec tailshell tailscale status`.

**SSH hangs then times out** — the target host is not reachable on the tailnet.
Confirm it appears in `tailscale status` and that your ACLs permit the
connection. Remember `--accept-dns=false` in the compose defaults means
MagicDNS names may not resolve; use the `100.x.y.z` address or drop that flag.

**`Host key verification failed`** — the container's `/root/.ssh/known_hosts` is
fresh on each new volume. Use `accept-new`, or mount a persistent known_hosts.

**Need inbound connections too** — userspace mode only proxies outbound traffic
through SOCKS5. Incoming connections require kernel networking (drop
`TS_USERSPACE=true` and add `/dev/net/tun` plus `NET_ADMIN`), or
`tailscale serve` / `tailscale funnel`.

## Files

- `Containerfile` — the image definition
- `docker-compose.yml` — optional compose setup with persistent state
- `.github/workflows/build.yml` — CI: multi-arch build, push to GHCR, verification
