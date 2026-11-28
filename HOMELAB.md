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

Every command below runs on the LXC as root unless the step says otherwise. Paths: compose file `/opt/mcp/docker-compose.yml`, this repo `/opt/mcp/hevy-mcp`.

### Step 1. Get a Hevy API key (in a browser; needs Hevy Pro)
Go to `https://hevy.com/settings?developer` and generate a key. It only ever goes into `/opt/mcp/.env`.

### Step 2. Create the GitHub OAuth app (in a browser)
github.com → Settings → Developer settings → **OAuth Apps** → New OAuth App:

| Field | Value |
| --- | --- |
| Application name | `Hevy MCP (homelab)` |
| Homepage URL | `https://hevy-mcp.mikehabibi.com` |
| Redirect / callback URL | `https://hevy-mcp.mikehabibi.com/.auth/github/callback` |
| Allow wildcard matching, Enable Device Flow, Expire user access tokens | all unchecked |

Click **Register application**, copy the Client ID, then **Generate a new client secret** and copy it.

### Step 3. Clone this repo
```bash
cd /opt/mcp
git clone https://github.com/mikehabibi/hevy-mcp.git hevy-mcp
```
Already cloned? Update it instead: `git -C /opt/mcp/hevy-mcp pull`

### Step 4. Add the secrets to `.env`
```bash
nano /opt/mcp/.env
```
Add these three lines with your values from Steps 1 and 2:
```bash
HEVY_API_KEY=your-hevy-api-key
HEVY_GH_CLIENT_ID=Ov23li...
HEVY_GH_CLIENT_SECRET=...
```

### Step 5. Back up the compose file and open it
```bash
cd /opt/mcp
cp docker-compose.yml docker-compose.yml.bak
nano docker-compose.yml
```

### Step 6. Add the two Hevy services
Paste this just above the `  cloudflared:` line, indented two spaces like the other services. `hevy-auth` mirrors `paprika-auth`; if yours has extra lines, copy them over with "paprika" changed to "hevy".
```yaml
  hevy-server:
    build: { context: ./hevy-mcp, dockerfile: Dockerfile.cloud }
    restart: unless-stopped
    environment:
      HEVY_API_KEY: ${HEVY_API_KEY}
      HEVY_MCP_TELEMETRY: "0"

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

### Step 7. Add `hevy-auth` to cloudflared
In the `cloudflared` service, change its `depends_on` line to:
```yaml
    depends_on: [heb-auth, paprika-auth, hevy-auth]
```

### Step 8. Add the volume, then save
In the top-level `volumes:` section at the bottom of the file, add:
```yaml
  hevy-auth-data:
```
Save and exit: Ctrl+O, Enter, Ctrl+X.

### Step 9. Check the compose file
```bash
cd /opt/mcp
docker compose config -q && echo OK      # only "OK" if the file is valid
docker compose config --services         # includes hevy-server and hevy-auth
grep -c '^HEVY_' .env                    # 3
```
An error from `config -q` is almost always indentation. To start over: `cp docker-compose.yml.bak docker-compose.yml`, then repeat Steps 5–8.

### Step 10. Build and start the Hevy server, and turn on auto-updates
```bash
cd /opt/mcp
bash hevy-mcp/deploy/install-autoupdate.sh
```
The first build takes a few minutes. It ends by listing the `hevy-mcp-update.timer` schedule. Only `hevy-server` is built; HEB and Paprika aren't touched.

### Step 11. Start the GitHub sign-in in front of it
```bash
cd /opt/mcp
docker compose up -d hevy-auth cloudflared
```
This creates `hevy-auth` and builds nothing. (Preview it first with `docker compose up -d --dry-run hevy-auth cloudflared`.)

### Step 12. Verify
```bash
cd /opt/mcp
docker compose ps                                          # hevy-server and hevy-auth "Up"; HEB/Paprika CREATED times unchanged
curl -si https://hevy-mcp.mikehabibi.com/mcp | head -1     # expect HTTP 401: the sign-in is in front
```

### Step 13. Connect Claude (in a browser)
claude.ai → Customize → Connectors → **Add custom connector**: name `Hevy (homelab)`, URL `https://hevy-mcp.mikehabibi.com/mcp`. Click Connect → Sign in with GitHub → approve. Duet picks it up automatically.

Suggested tool permissions: **Allow** the `get-*` and `search-*` tools; **Ask** for `create-*`, `update-*` and `replace-workout-exercises` (the Hevy API has no deletes); **Block** `feedback` (it files a report with the upstream project).

## Day to day

- **Ship a change:** push to `main` on this fork. The LXC deploys it within about 5 minutes.
- **Pick up upstream releases:** click **Sync fork** on the GitHub repo page; the LXC deploys it like any other commit. This is manual on purpose, so new upstream code never reaches the server holding your Hevy key without you choosing it.
- **Check deploys:** `journalctl -u hevy-mcp-update -n 20`
- **Deploy now:** `systemctl start hevy-mcp-update`, or `bash /opt/mcp/hevy-mcp/deploy/update.sh --force` to rebuild even with no new commit.
- **Logs:** `docker compose -f /opt/mcp/docker-compose.yml logs --tail 30 hevy-server hevy-auth`

GitHub Actions stays disabled on this fork: the upstream workflows publish npm packages and deploy the hosted Cloudflare Worker, and none of that applies here.
