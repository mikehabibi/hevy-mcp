# Homelab deployment (mikehabibi fork)

This fork runs on the Proxmox `mcp` LXC (`mcp.lan`, `/opt/mcp`) next to the HEB and Paprika MCP servers, using the same pattern:

```
Claude / Duet → hevy-mcp.mikehabibi.com (Cloudflare) → proxmox-mcp tunnel → hevy-auth (mcp-auth-proxy, GitHub sign-in) → hevy-server (supergateway → stdio hevy-mcp)
```

Files added by this fork:

| File | Purpose |
| --- | --- |
| `Dockerfile.cloud` | Builds the upstream stdio server and serves it on `:8000/mcp` with supergateway. Telemetry is off (`HEVY_MCP_TELEMETRY=0`). |
| `deploy/update.sh` | Fast-forwards to `origin/main` and rebuilds `hevy-server` when there's a new commit. A failed build leaves the running container alone and is retried next run. |
| `deploy/hevy-mcp-update.{service,timer}` | Runs `update.sh` every 5 minutes. |
| `deploy/install-autoupdate.sh` | One-time setup: runs the first deploy, then installs the timer. |

The Cloudflare side is already in place: the `proxmox-mcp` tunnel routes `hevy-mcp.mikehabibi.com` to `http://hevy-auth:80`, with a proxied CNAME.

## One-time setup

### 1. Hevy API key (needs Hevy Pro)
hevy.com → Settings → Developer (`https://hevy.com/settings?developer`) → generate a key. You'll paste it into `.env` on the LXC only.

### 2. GitHub OAuth app
github.com → Settings → Developer settings → **OAuth Apps** → New OAuth App:

| Field | Value |
| --- | --- |
| Application name | `Hevy MCP (homelab)` |
| Homepage URL | `https://hevy-mcp.mikehabibi.com` |
| Authorization callback URL | `https://hevy-mcp.mikehabibi.com/.auth/github/callback` |

Copy the Client ID, then generate and copy a client secret.

### 3. Clone and configure (on the LXC)
```bash
cd /opt/mcp
git clone https://github.com/mikehabibi/hevy-mcp.git hevy
nano .env        # add the three lines below
```
```bash
HEVY_API_KEY=your-hevy-api-key
HEVY_GH_CLIENT_ID=Ov23li...
HEVY_GH_CLIENT_SECRET=...
```

### 4. Add to `/opt/mcp/docker-compose.yml`
Under `services:` (the `hevy-auth` block mirrors `paprika-auth`):
```yaml
  hevy-server:
    build: { context: ./hevy, dockerfile: Dockerfile.cloud }
    restart: unless-stopped
    environment:
      HEVY_API_KEY: ${HEVY_API_KEY}
      HEVY_MCP_TELEMETRY: "0"
    # ports: ["8003:8000"]     # uncomment only to test on the LAN with MCP Inspector

  hevy-auth:
    image: ghcr.io/sigbit/mcp-auth-proxy:latest
    restart: unless-stopped
    depends_on: [hevy-server]
    environment:
      EXTERNAL_URL: https://hevy-mcp.${DOMAIN}
      NO_AUTO_TLS: "true"
      DATA_PATH: /data
      TRUSTED_PROXIES: 172.16.0.0/12
      GITHUB_CLIENT_ID: ${HEVY_GH_CLIENT_ID}
      GITHUB_CLIENT_SECRET: ${HEVY_GH_CLIENT_SECRET}
      GITHUB_ALLOWED_USERS: ${GITHUB_ALLOWED_USERS}
    command: ["http://hevy-server:8000"]
    volumes: [hevy-auth-data:/data]
```
Add `hevy-auth` to cloudflared's `depends_on`, and `hevy-auth-data:` under the top-level `volumes:`.

### 5. Build, start, and turn on auto-updates
```bash
cd /opt/mcp
docker compose config -q                       # prints nothing if the file is valid
bash hevy/deploy/install-autoupdate.sh         # builds and starts hevy-server, then installs the timer
docker compose up -d hevy-auth cloudflared
docker compose ps hevy-server hevy-auth        # both "Up"
curl -si https://hevy-mcp.mikehabibi.com/mcp | head -1   # expect 401: the sign-in is in front
```

### 6. Connect Claude
claude.ai → Customize → Connectors → **Add custom connector**: name `Hevy (homelab)`, URL `https://hevy-mcp.mikehabibi.com/mcp`. Connect → Sign in with GitHub → approve. Duet picks it up automatically.

Suggested tool permissions: **Allow** the `get-*` and `search-*` tools; **Ask** for `create-*`, `update-*` and `replace-workout-exercises` (the Hevy API has no deletes); **Block** `feedback` (it files a report with the upstream project).

## Day to day

- **Ship a change:** push to `main` on this fork. The LXC deploys it within about 5 minutes.
- **Pick up upstream releases:** click **Sync fork** on the GitHub repo page; the LXC deploys it like any other commit. This is manual on purpose, so new upstream code never reaches the server holding your Hevy key without you choosing it.
- **Check deploys:** `journalctl -u hevy-mcp-update -n 20`
- **Deploy now:** `systemctl start hevy-mcp-update`, or `bash /opt/mcp/hevy/deploy/update.sh --force` to rebuild even with no new commit.
- **Logs:** `docker compose -f /opt/mcp/docker-compose.yml logs --tail 30 hevy-server hevy-auth`

GitHub Actions stays disabled on this fork: the upstream workflows publish npm packages and deploy the hosted Cloudflare Worker, and none of that applies here.
